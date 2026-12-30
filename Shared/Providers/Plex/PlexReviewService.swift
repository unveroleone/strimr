import Foundation
import Observation

/// Whom each account blocked since the app started. Shared, because every connected server has a review service.
@MainActor
@Observable
final class PlexBlockedUsers {
    static let shared = PlexBlockedUsers()

    var idsByAccount: [String: Set<String>] = [:]
}

/// Reviews of Plex's community and, from the server's own metadata, of professional critics.
@MainActor
@Observable
final class PlexReviewService: MediaReviewService {
    private struct CommentAttempt: Hashable {
        let accountID: String
        let reviewID: String
        let message: String
    }

    @ObservationIgnored private let context: PlexAPIContext
    @ObservationIgnored private var knownCommentIDs: [String: Set<String>] = [:]
    /// The comments that may have been published although sending them failed, with those that were already there.
    @ObservationIgnored private var unconfirmedComments: [CommentAttempt: Set<String>] = [:]
    @ObservationIgnored private let blockedUsers: PlexBlockedUsers

    init(context: PlexAPIContext, blockedUsers: PlexBlockedUsers? = nil) {
        self.context = context
        self.blockedUsers = blockedUsers ?? .shared
    }

    func supportsReviews(of media: MediaItem) -> Bool {
        switch media.type {
        case .movie, .series, .season, .episode:
            true
        case .clip, .collection, .playlist, .folder, .unknown:
            false
        }
    }

    // MARK: - Reviews

    func communityReviews(of media: MediaItem, after cursor: String?) async throws -> ReviewPage<MediaReview> {
        // The community only knows titles matched by Plex's own agent.
        guard let metadataID = media.plexGuidID else {
            return ReviewPage(items: [], nextCursor: nil)
        }
        let connection = try await readingRepository().getReviews(metadataID: metadataID, after: cursor)
        let ownUserID = context.watchlistAccount?.userID
        return ReviewPage(
            items: connection.nodes.compactMap(\.review).compactMap { activity in
                var review = MediaReview(activity: activity)
                review?.isMine = ownUserID != nil && activity.user.id == ownUserID
                return review
            },
            nextCursor: connection.nextCursor,
        )
    }

    func criticReviews(of media: MediaItem) async throws -> [MediaReview] {
        let reviews = try await MetadataRepository(context: context).getReviews(ratingKey: media.id)
        var seenIDs: Set<String> = []
        return reviews.enumerated()
            .compactMap { MediaReview(critic: $1, fallbackID: String($0)) }
            .filter { seenIDs.insert($0.id).inserted }
    }

    // MARK: - Accounts

    /// Reading works with any account that reaches Plex. The tokens arrive and change after this service is made.
    private func readingRepository() throws -> PlexCommunityRepository {
        guard let token = context.watchlistAuthToken ?? context.authTokenCloud else {
            throw PlexAPIError.missingAuthToken
        }
        return repository(token: token)
    }

    /// Only the profile's own account may write, so nobody posts under the name of the account behind the server.
    private func writingAccount() throws -> PlexAPIContext.WatchlistAccount {
        guard let account = context.watchlistAccount else {
            throw PlexAPIError.missingAuthToken
        }
        return account
    }

    private func writingRepository() throws -> PlexCommunityRepository {
        try repository(token: writingAccount().token)
    }

    private func repository(token: String) -> PlexCommunityRepository {
        PlexCommunityRepository(
            authToken: token,
            clientIdentifier: context.clientIdentifier,
            session: context.session,
        )
    }

    var accountID: String? {
        context.watchlistAccount?.userID
    }

    var blockedAuthorIDs: Set<String> {
        accountID.flatMap { blockedUsers.idsByAccount[$0] } ?? []
    }

    // MARK: - Reactions

    func setReaction(_ reaction: ReviewReaction?, reviewID: String) async throws -> ReviewReactions {
        let answer = try await writingRepository().react(to: reviewID, type: reaction?.rawValue)
        var reactions = ReviewReactions(answer)
        // Plex accepted the change. Its web client does not read the reaction in the answer either.
        reactions.mine = reaction
        return reactions
    }

    // MARK: - Comments

    func comments(reviewID: String, after cursor: String?) async throws -> ReviewPage<ReviewComment> {
        let ownUserID = context.watchlistAccount?.userID
        let connection = try await readingRepository().getComments(activityID: reviewID, after: cursor)
        let nodes = connection.nodes
        knownCommentIDs[reviewID, default: []].formUnion(nodes.map(\.id))
        let comments = nodes.compactMap { node -> ReviewComment? in
            guard node.status != .rejected, let user = node.user, let author = ReviewAuthor(user: user),
                  let message = node.message, !message.isBlank
            else { return nil }
            return ReviewComment(
                id: node.id,
                author: author,
                date: node.date,
                message: message,
                isMine: user.id == ownUserID,
            )
        }
        return ReviewPage(
            items: Self.oldestFirst(comments),
            nextCursor: connection.nextCursor,
        )
    }

    /// Plex already sorts them this way across pages; this only holds a page to it.
    private static func oldestFirst(_ comments: [ReviewComment]) -> [ReviewComment] {
        let dates = comments.compactMap(\.date)
        guard dates.count == comments.count else { return comments }
        return zip(comments, dates).sorted { $0.1 < $1.1 }.map(\.0)
    }

    /// Never sends a comment twice: when an earlier attempt failed, it may still have been published, for example when
    /// only the answer was lost. Sending the same text again then looks for it first.
    func addComment(_ message: String, reviewID: String) async throws -> ReviewComment {
        let account = try writingAccount()
        let repository = repository(token: account.token)
        let attempt = CommentAttempt(accountID: account.userID, reviewID: reviewID, message: message)

        if let knownIDs = unconfirmedComments[attempt] {
            let latest = try await repository.getLatestComments(activityID: reviewID)
            if let published = latest.first(where: { comment in
                comment.user?.id == account.userID && !knownIDs.contains(comment.id)
                    && comment.status != .rejected
                    && comment.message?.trimmingCharacters(in: .whitespacesAndNewlines) == message
            }) {
                return confirm(published, attempt: attempt)
            }
            // The profile may have changed its account while the comments loaded.
            guard accountID == account.userID else { throw PlexAPIError.missingAuthToken }
        } else {
            unconfirmedComments[attempt] = knownCommentIDs[reviewID] ?? []
        }

        let comment = try await repository.createComment(activityID: reviewID, message: message)
        guard comment.status != .rejected else {
            unconfirmedComments[attempt] = nil
            throw PlexAPIError.invalidResponse
        }
        return confirm(comment, attempt: attempt)
    }

    private func confirm(
        _ comment: PlexCommunityComment,
        attempt: CommentAttempt,
    ) -> ReviewComment {
        unconfirmedComments[attempt] = nil
        knownCommentIDs[attempt.reviewID, default: []].insert(comment.id)
        return ReviewComment(
            id: comment.id,
            author: ReviewAuthor(
                id: attempt.accountID,
                name: comment.user?.name ?? "",
                avatarURL: comment.user?.avatarURL,
            ),
            date: comment.date ?? .now,
            message: comment.message ?? attempt.message,
            isMine: true,
        )
    }

    func deleteComment(id: String, reviewID: String) async throws {
        try await writingRepository().removeComment(id: id, activityID: reviewID)
    }

    // MARK: - Moderation

    func reportReasons() async throws -> [ReviewReportReason] {
        try await writingRepository().getReportReasons().map { ReviewReportReason(id: $0.id, title: $0.title) }
    }

    func report(reviewID: String, commentID: String?, reasonID: String) async throws {
        let repository = try writingRepository()
        if let commentID {
            try await repository.report(commentID: commentID, activityID: reviewID, reasonID: reasonID)
        } else {
            try await repository.report(activityID: reviewID, reasonID: reasonID)
        }
    }

    func block(authorID: String) async throws {
        let account = try writingAccount()
        try await repository(token: account.token).block(userID: authorID)
        blockedUsers.idsByAccount[account.userID, default: []].insert(authorID)
    }
}

extension MediaReview {
    /// Nil without a text to show, and for the reviews Plex's own apps hide.
    init?(activity: PlexCommunityActivity) {
        guard let author = ReviewAuthor(user: activity.user), !activity.isMuted, activity.status != .rejected,
              let message = activity.message?.trimmingCharacters(in: .whitespacesAndNewlines), !message.isEmpty
        else { return nil }
        self.init(
            id: activity.id,
            source: .community,
            author: author,
            date: activity.date,
            rating: UserRating(serverValue: activity.rating),
            message: message,
            hasSpoilers: activity.hasSpoilers,
            reactions: ReviewReactions(activity.reactions),
            commentCount: activity.commentCount,
        )
    }

    init?(critic review: PlexReview, fallbackID: String) {
        guard let message = review.text?.trimmingCharacters(in: .whitespacesAndNewlines), !message.isEmpty else {
            return nil
        }
        let critic = review.critic.flatMap { $0.isBlank ? nil : $0 }
        let publication = review.publication.flatMap { $0.isBlank ? nil : $0 }
        guard let name = critic ?? publication else { return nil }
        self.init(
            id: "critic-\(review.id ?? fallbackID)",
            source: .critic,
            author: ReviewAuthor(id: nil, name: name),
            publication: critic == nil ? nil : publication,
            verdict: Verdict(image: review.image),
            message: message,
            link: review.link,
        )
    }
}

extension MediaReview.Verdict {
    /// Plex names an image of its own, such as `rottentomatoes://image.review.fresh`.
    init?(image: String?) {
        switch image?.split(separator: ".").last {
        case "fresh":
            self = .fresh
        case "rotten":
            self = .rotten
        default:
            return nil
        }
    }
}

extension ReviewReactions {
    /// Leaves out the reactions Plex added since.
    init(_ reactions: PlexCommunityReactions) {
        let count = reactions.count?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var kinds: [ReviewReaction] = []
        for kind in reactions.types.compactMap(ReviewReaction.init) where !kinds.contains(kind) {
            kinds.append(kind)
        }
        self.init(
            mine: reactions.mine.flatMap(ReviewReaction.init),
            countLabel: count.isEmpty || count == "0" ? nil : count,
            kinds: kinds,
        )
    }
}

extension ReviewAuthor {
    /// Nil for the users Plex's own apps hide.
    init?(user: PlexCommunityUser) {
        guard !user.isConcealed, !user.name.isEmpty else { return nil }
        self.init(id: user.id, name: user.name, avatarURL: user.avatarURL)
    }
}
