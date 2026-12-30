import Foundation
import Observation

/// Sends the reactions to one review one after the other, also when the review was closed and opened again meanwhile.
@MainActor
final class ReviewReactionQueue {
    private(set) var last: Task<Void, Never>?

    func add(_ send: @escaping @MainActor () async -> Void) {
        let previous = last
        last = Task {
            await previous?.value
            await send()
        }
    }
}

/// One review with its reactions and comments.
@MainActor
@Observable
final class ReviewDetailViewModel {
    /// The limit of Plex's own apps, in the units `commentLength` counts.
    static let maxCommentLength = 300

    private(set) var review: MediaReview
    private(set) var isLoadingComments = false
    private(set) var commentsFailedToLoad = false
    private(set) var isSendingComment = false
    private(set) var reportReasons: [ReviewReportReason] = []
    var draft = ""
    /// Set when a reaction, comment, report or block did not go through.
    var actionErrorMessage: String?

    @ObservationIgnored private let service: any MediaReviewService
    /// Everything here is done with the account the review was opened with, or not at all.
    @ObservationIgnored private let accountID: String?
    @ObservationIgnored private let onChange: ((inout MediaReview) -> Void) -> Void
    private var loadedComments: [ReviewComment] = []
    /// Written here. They stay at the end until the page they are on is loaded.
    private var sentComments: [ReviewComment] = []
    private var nextCursor: String?
    @ObservationIgnored private var usedCursors: Set<String> = []
    private var hasLoadedComments = false
    /// What the server last confirmed, restored when a change fails.
    @ObservationIgnored private var confirmedReactions: ReviewReactions
    @ObservationIgnored private let reactionQueue: ReviewReactionQueue
    /// A page that was on its way while they were deleted can still hold them.
    private var deletedCommentIDs: Set<String> = []

    init(
        review: MediaReview,
        service: any MediaReviewService,
        reactionQueue: ReviewReactionQueue? = nil,
        onChange: @escaping ((inout MediaReview) -> Void) -> Void = { _ in },
    ) {
        self.review = review
        self.service = service
        self.reactionQueue = reactionQueue ?? ReviewReactionQueue()
        self.onChange = onChange
        accountID = service.accountID
        confirmedReactions = review.reactions
    }

    /// Hands what changes back to the list the review was opened from.
    convenience init(review: MediaReview, reviews: MediaReviewsViewModel) {
        self.init(
            review: review,
            service: reviews.service,
            reactionQueue: reviews.reactionQueue(for: review.id),
        ) { reviews.update(review.id, $0) }
    }

    /// Critics' reviews come from outside the community, so nobody can react to them or comment on them.
    var supportsDiscussion: Bool {
        review.source == .community
    }

    var canInteract: Bool {
        supportsDiscussion && accountID != nil && service.accountID == accountID
    }

    var comments: [ReviewComment] {
        let blocked = service.blockedAuthorIDs
        let loadedIDs = Set(loadedComments.map(\.id))
        return (loadedComments + sentComments.filter { !loadedIDs.contains($0.id) })
            .filter { !deletedCommentIDs.contains($0.id) && !($0.author.id.map(blocked.contains) ?? false) }
    }

    /// The provider's count until all comments are here: it can include those of blocked people.
    var commentCount: Int {
        hasLoadedComments && !hasMoreComments ? comments.count : review.commentCount
    }

    var hasMoreComments: Bool {
        nextCursor != nil
    }

    var trimmedDraft: String {
        draft.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Counted like Plex's web client does, where most emoji take two or more.
    var commentLength: Int {
        trimmedDraft.utf16.count
    }

    var canSendComment: Bool {
        canInteract && !isSendingComment && commentLength > 0 && commentLength <= Self.maxCommentLength
    }

    // MARK: - Reactions

    /// Choosing the current reaction again removes it. Taps queue up, so the server ends on the last one.
    func toggleReaction(_ reaction: ReviewReaction) {
        guard canInteract else { return }
        let target = review.reactions.mine == reaction ? nil : reaction
        review.reactions.mine = target
        reactionQueue.add { await self.send(target) }
    }

    /// Waits for the reactions sent so far.
    func settleReactions() async {
        await reactionQueue.last?.value
    }

    private func send(_ target: ReviewReaction?) async {
        // A later tap already replaced this one.
        guard review.reactions.mine == target, confirmedReactions.mine != target else { return }
        guard canInteract else {
            review.reactions = confirmedReactions
            return
        }
        do {
            let confirmed = try await service.setReaction(target, reviewID: review.id)
            confirmedReactions = confirmed
            if review.reactions.mine == target {
                review.reactions = confirmed
            }
            onChange { $0.reactions = confirmed }
        } catch {
            if review.reactions.mine == target {
                review.reactions = confirmedReactions
            }
            fail(with: error, fallback: String(localized: "reviews.error.reaction"))
        }
    }

    // MARK: - Comments

    func loadCommentsIfNeeded() async {
        guard supportsDiscussion, !hasLoadedComments else { return }
        await loadMoreComments()
    }

    func loadMoreComments() async {
        guard supportsDiscussion, !isLoadingComments, !hasLoadedComments || nextCursor != nil else { return }
        isLoadingComments = true
        commentsFailedToLoad = false
        defer { isLoadingComments = false }

        do {
            let page = try await service.comments(reviewID: review.id, after: nextCursor)
            hasLoadedComments = true
            nextCursor = page.nextCursor.flatMap { usedCursors.insert($0).inserted ? $0 : nil }
            var known = Set(loadedComments.map(\.id))
            loadedComments += page.items.filter { known.insert($0.id).inserted }
        } catch {
            guard !Task.isCancelled, !error.isCancellation else { return }
            ErrorReporter.capture(error)
            commentsFailedToLoad = true
        }
    }

    func sendComment() async {
        guard canSendComment else { return }
        let sentDraft = draft
        isSendingComment = true
        defer { isSendingComment = false }

        do {
            let comment = try await service.addComment(trimmedDraft, reviewID: review.id)
            if !comments.contains(where: { $0.id == comment.id }) {
                sentComments.append(comment)
                changeCommentCount(by: 1)
            }
            // Text typed while the comment was sent stays.
            if draft == sentDraft {
                draft = ""
            }
        } catch {
            fail(with: error, fallback: String(localized: "reviews.error.comment"))
        }
    }

    func deleteComment(_ comment: ReviewComment) async {
        guard canInteract, comment.isMine else { return }
        do {
            try await service.deleteComment(id: comment.id, reviewID: review.id)
            guard comments.contains(where: { $0.id == comment.id }) else { return }
            deletedCommentIDs.insert(comment.id)
            changeCommentCount(by: -1)
        } catch {
            fail(with: error, fallback: String(localized: "reviews.error.deleteComment"))
        }
    }

    private func changeCommentCount(by change: Int) {
        review.commentCount = max(review.commentCount + change, 0)
        onChange { $0.commentCount = max($0.commentCount + change, 0) }
    }

    // MARK: - Moderation

    func loadReportReasonsIfNeeded() async {
        guard canInteract, reportReasons.isEmpty else { return }
        do {
            reportReasons = try await service.reportReasons()
        } catch {
            fail(with: error, fallback: String(localized: "reviews.error.report"))
        }
    }

    /// Returns whether the report was sent. Without a comment it is about the review.
    func report(_ comment: ReviewComment? = nil, reason: ReviewReportReason) async -> Bool {
        guard canInteract else { return false }
        do {
            try await service.report(reviewID: review.id, commentID: comment?.id, reasonID: reason.id)
            return true
        } catch {
            fail(with: error, fallback: String(localized: "reviews.error.report"))
            return false
        }
    }

    /// Returns whether the author is blocked now, which hides what they wrote everywhere.
    func block(_ author: ReviewAuthor) async -> Bool {
        guard canInteract, let authorID = author.id else { return false }
        do {
            try await service.block(authorID: authorID)
            return true
        } catch {
            fail(with: error, fallback: String(localized: "reviews.error.block"))
            return false
        }
    }

    private func fail(with error: Error, fallback: String) {
        guard !error.isCancellation else { return }
        if case let MediaReviewError.refused(message) = error {
            actionErrorMessage = message
            return
        }
        ErrorReporter.capture(error)
        actionErrorMessage = fallback
    }
}
