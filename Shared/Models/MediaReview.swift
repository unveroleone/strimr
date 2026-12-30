import Foundation

/// A written review of a title, by a user of the provider's community or by a professional critic.
nonisolated struct MediaReview: Identifiable, Hashable, Sendable {
    enum Source: Hashable, Sendable {
        case community
        case critic
    }

    enum Verdict: Hashable, Sendable {
        case fresh
        case rotten
    }

    let id: String
    let source: Source
    let author: ReviewAuthor
    /// Where a critic published the review.
    var publication: String?
    var date: Date?
    var rating: UserRating?
    var verdict: Verdict?
    let message: String
    var hasSpoilers = false
    var reactions = ReviewReactions()
    var commentCount = 0
    /// The full text of a critic's review, which is only an excerpt here.
    var link: URL?
    /// Written by the active profile's account, which cannot report or block itself.
    var isMine = false
}

nonisolated struct ReviewAuthor: Hashable, Sendable {
    /// Nil for critics, who have no account.
    let id: String?
    let name: String
    var avatarURL: URL?
}

/// The reactions Plex offers, in the order its apps show them.
nonisolated enum ReviewReaction: String, CaseIterable, Hashable, Sendable {
    case like = "LIKE"
    case dislike = "DISLIKE"
    case love = "LOVE"
    case laugh = "LAUGH"
    case applaud = "APPLAUD"
    case question = "QUESTION"
}

nonisolated struct ReviewReactions: Hashable, Sendable {
    var mine: ReviewReaction?
    /// Already formatted by the provider, such as "11" or "1.2K". Nil when nobody reacted.
    var countLabel: String?
    /// The kinds of reactions the review got.
    var kinds: [ReviewReaction] = []
}

nonisolated struct ReviewComment: Identifiable, Hashable, Sendable {
    let id: String
    let author: ReviewAuthor
    var date: Date?
    let message: String
    /// Written by the active profile's account, which can delete it.
    var isMine = false
}

nonisolated struct ReviewReportReason: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
}

nonisolated struct ReviewPage<Element: Sendable>: Sendable {
    let items: [Element]
    /// Nil on the last page.
    let nextCursor: String?
}
