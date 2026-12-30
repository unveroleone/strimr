import Foundation
import Observation
@testable import Strimr

@MainActor
@Observable
final class FakeReviewService: MediaReviewService {
    struct Failure: Error {}

    /// Pages by the cursor that asks for them, an empty one for the first.
    var reviewPages: [String: ReviewPage<MediaReview>] = [:]
    var critics: [MediaReview] = []
    private(set) var requestedCursors: [String?] = []

    var onComments: (String?) async throws -> ReviewPage<ReviewComment> = { _ in
        ReviewPage(items: [], nextCursor: nil)
    }

    var onReaction: (ReviewReaction?) async throws -> ReviewReactions = { ReviewReactions(mine: $0) }
    var onComment: (String) async throws -> ReviewComment = { _ in throw Failure() }

    var accountID: String? = "me"
    private(set) var blockedAuthorIDs: Set<String> = []

    func supportsReviews(of _: MediaItem) -> Bool {
        true
    }

    func communityReviews(of _: MediaItem, after cursor: String?) async throws -> ReviewPage<MediaReview> {
        requestedCursors.append(cursor)
        guard let page = reviewPages[cursor ?? ""] else { throw Failure() }
        return page
    }

    func criticReviews(of _: MediaItem) async throws -> [MediaReview] {
        critics
    }

    func setReaction(_ reaction: ReviewReaction?, reviewID _: String) async throws -> ReviewReactions {
        try await onReaction(reaction)
    }

    func comments(reviewID _: String, after cursor: String?) async throws -> ReviewPage<ReviewComment> {
        try await onComments(cursor)
    }

    func addComment(_ message: String, reviewID _: String) async throws -> ReviewComment {
        try await onComment(message)
    }

    func deleteComment(id _: String, reviewID _: String) async throws {}

    func reportReasons() async throws -> [ReviewReportReason] {
        throw Failure()
    }

    func report(reviewID _: String, commentID _: String?, reasonID _: String) async throws {
        throw Failure()
    }

    func block(authorID: String) async throws {
        blockedAuthorIDs.insert(authorID)
    }
}

extension MediaReview {
    static func make(id: String, authorID: String = "author") -> MediaReview {
        MediaReview(
            id: id,
            source: .community,
            author: ReviewAuthor(id: authorID, name: "Author"),
            message: "A review",
        )
    }
}

extension ReviewComment {
    static func make(id: String, authorID: String = "author", message: String = "A comment") -> ReviewComment {
        ReviewComment(id: id, author: ReviewAuthor(id: authorID, name: "Author"), message: message)
    }
}
