import Foundation

/// Reviews of titles, and the reactions and comments on them.
@MainActor
protocol MediaReviewService: AnyObject {
    func supportsReviews(of media: MediaItem) -> Bool
    /// The account of its own the active profile reacts, comments, reports and blocks with. Nil when it can only read.
    /// Can change while a page is open.
    var accountID: String? { get }
    /// Whom that account blocked since the app started. The provider leaves out everyone blocked before.
    var blockedAuthorIDs: Set<String> { get }

    /// Reviews with a text, newest first. A page can hold fewer items than asked, even none, and still have a next one.
    func communityReviews(of media: MediaItem, after cursor: String?) async throws -> ReviewPage<MediaReview>
    func criticReviews(of media: MediaItem) async throws -> [MediaReview]

    /// A nil reaction removes the profile's own.
    func setReaction(_ reaction: ReviewReaction?, reviewID: String) async throws -> ReviewReactions

    /// Oldest first.
    func comments(reviewID: String, after cursor: String?) async throws -> ReviewPage<ReviewComment>
    func addComment(_ message: String, reviewID: String) async throws -> ReviewComment
    func deleteComment(id: String, reviewID: String) async throws

    func reportReasons() async throws -> [ReviewReportReason]
    /// Reports a comment of the review, or the review itself without a comment ID.
    func report(reviewID: String, commentID: String?, reasonID: String) async throws
    func block(authorID: String) async throws
}

enum MediaReviewError: Error {
    case unsupported
    /// The provider refused the request; the message comes from it.
    case refused(message: String)
}

final class UnsupportedMediaReviewService: MediaReviewService {
    let accountID: String? = nil
    let blockedAuthorIDs: Set<String> = []

    func supportsReviews(of _: MediaItem) -> Bool {
        false
    }

    func communityReviews(of _: MediaItem, after _: String?) async throws -> ReviewPage<MediaReview> {
        throw MediaReviewError.unsupported
    }

    func criticReviews(of _: MediaItem) async throws -> [MediaReview] {
        throw MediaReviewError.unsupported
    }

    func setReaction(_: ReviewReaction?, reviewID _: String) async throws -> ReviewReactions {
        throw MediaReviewError.unsupported
    }

    func comments(reviewID _: String, after _: String?) async throws -> ReviewPage<ReviewComment> {
        throw MediaReviewError.unsupported
    }

    func addComment(_: String, reviewID _: String) async throws -> ReviewComment {
        throw MediaReviewError.unsupported
    }

    func deleteComment(id _: String, reviewID _: String) async throws {
        throw MediaReviewError.unsupported
    }

    func reportReasons() async throws -> [ReviewReportReason] {
        throw MediaReviewError.unsupported
    }

    func report(reviewID _: String, commentID _: String?, reasonID _: String) async throws {
        throw MediaReviewError.unsupported
    }

    func block(authorID _: String) async throws {
        throw MediaReviewError.unsupported
    }
}
