#if DEBUG
    import Foundation
    import Observation

    /// Made-up reviews, the same for every title: demo mode never talks to a server.
    @MainActor
    @Observable
    final class DemoReviewService: MediaReviewService {
        private static let ownAuthor = ReviewAuthor(id: "demo-user-me", name: "You")

        let accountID: String? = DemoReviewService.ownAuthor.id
        private var reviews = DemoReviewService.community
        private var comments = DemoReviewService.discussions
        private(set) var blockedAuthorIDs: Set<String> = []

        func supportsReviews(of media: MediaItem) -> Bool {
            [.movie, .series, .season, .episode].contains(media.type)
        }

        func communityReviews(of _: MediaItem, after _: String?) async throws -> ReviewPage<MediaReview> {
            ReviewPage(items: reviews, nextCursor: nil)
        }

        func criticReviews(of _: MediaItem) async throws -> [MediaReview] {
            Self.critics
        }

        // MARK: - Interaction

        func setReaction(_ reaction: ReviewReaction?, reviewID: String) async throws -> ReviewReactions {
            guard let index = reviews.firstIndex(where: { $0.id == reviewID }) else {
                throw MediaReviewError.unsupported
            }
            var reactions = reviews[index].reactions
            var count = reactions.countLabel.flatMap(Int.init) ?? 0
            if let mine = reactions.mine {
                count -= 1
                reactions.kinds.removeAll { $0 == mine }
            }
            if let reaction {
                count += 1
                if !reactions.kinds.contains(reaction) {
                    reactions.kinds.append(reaction)
                }
            }
            reactions.mine = reaction
            reactions.countLabel = count > 0 ? String(count) : nil
            reviews[index].reactions = reactions
            return reactions
        }

        func comments(reviewID: String, after _: String?) async throws -> ReviewPage<ReviewComment> {
            ReviewPage(items: comments[reviewID] ?? [], nextCursor: nil)
        }

        func addComment(_ message: String, reviewID: String) async throws -> ReviewComment {
            let comment = ReviewComment(
                id: UUID().uuidString,
                author: Self.ownAuthor,
                date: .now,
                message: message,
                isMine: true,
            )
            comments[reviewID, default: []].append(comment)
            changeCommentCount(by: 1, reviewID: reviewID)
            return comment
        }

        func deleteComment(id: String, reviewID: String) async throws {
            comments[reviewID]?.removeAll { $0.id == id }
            changeCommentCount(by: -1, reviewID: reviewID)
        }

        private func changeCommentCount(by change: Int, reviewID: String) {
            guard let index = reviews.firstIndex(where: { $0.id == reviewID }) else { return }
            reviews[index].commentCount += change
        }

        func reportReasons() async throws -> [ReviewReportReason] {
            ["Spam", "Harassment", "Unmarked spoilers", "Something else"].map { ReviewReportReason(id: $0, title: $0) }
        }

        func report(reviewID _: String, commentID _: String?, reasonID _: String) async throws {}

        func block(authorID: String) async throws {
            blockedAuthorIDs.insert(authorID)
        }

        // MARK: - Content

        private static let community: [MediaReview] = [
            review(
                1,
                author: "Marlon K.",
                daysAgo: 2,
                rating: 9,
                """
                Slow in the best way. I put it on for the visuals and stayed for the people, who turned out to be the \
                best part of the whole thing. Watch it with good speakers, the low end shook my living room. I only \
                wish the middle had one scene less of everyone explaining the plan.
                """,
                reactions: ReviewReactions(mine: .love, countLabel: "11", kinds: [.love, .like, .applaud]),
                commentCount: 3,
            ),
            review(
                2,
                author: "halfpastnoir",
                daysAgo: 16,
                rating: 8,
                """
                Better than it has any right to be. It leaves the big questions open and asks a few of its own. The \
                last half hour is worth the evening alone.
                """,
                reactions: ReviewReactions(countLabel: "4", kinds: [.like]),
                commentCount: 1,
            ),
            review(
                3,
                author: "Tessa Rohr",
                daysAgo: 21,
                rating: 10,
                """
                I had the ending wrong the whole time. When the door opens and you see who is standing there, it all \
                falls into place.
                """,
                hasSpoilers: true,
                reactions: ReviewReactions(countLabel: "7", kinds: [.applaud, .love]),
            ),
            review(
                4,
                author: "couchpilot",
                daysAgo: 32,
                rating: 5,
                "Beautiful, but almost three hours long and you feel it. My partner fell asleep twice.",
                reactions: ReviewReactions(countLabel: "2", kinds: [.laugh, .question]),
            ),
            review(
                5,
                author: "Ilja",
                daysAgo: 39,
                rating: 8,
                "Second watch, liked it more. You notice how much the quiet scenes set up.",
            ),
        ]

        private static let discussions: [String: [ReviewComment]] = [
            "demo-review-1": [
                ReviewComment(
                    id: "demo-comment-1",
                    author: ReviewAuthor(id: "demo-user-2", name: "halfpastnoir"),
                    date: date(daysAgo: 1.8),
                    message: "Agreed. The scene in the rain stays with you.",
                ),
                ReviewComment(
                    id: "demo-comment-2",
                    author: ownAuthor,
                    date: date(daysAgo: 1.2),
                    message: "Which speakers do you have? Mine barely keep up with it.",
                    isMine: true,
                ),
                ReviewComment(
                    id: "demo-comment-3",
                    author: ReviewAuthor(id: "demo-user-5", name: "Ilja"),
                    date: date(daysAgo: 0.4),
                    message: "I could listen to them for another hour.",
                ),
            ],
            "demo-review-2": [
                ReviewComment(
                    id: "demo-comment-4",
                    author: ReviewAuthor(id: "demo-user-4", name: "couchpilot"),
                    date: date(daysAgo: 14),
                    message: "The last half hour is where I woke up again.",
                ),
            ],
        ]

        private static let critics: [MediaReview] = [
            critic(
                1,
                name: "Nora Field",
                publication: "The Evening Screen",
                verdict: .fresh,
                """
                A story with the patience to let its world breathe. Every frame looks lived in, and what goes on \
                underneath is stronger than it first appears.
                """,
            ),
            critic(
                2,
                name: "Pavel Ostrow",
                publication: "Reel Quarterly",
                verdict: .fresh,
                """
                More interested in loneliness than in answers. That will lose some viewers and win the rest for good.
                """,
            ),
            critic(
                3,
                name: "June Castell",
                publication: "Northside Film Review",
                verdict: .rotten,
                "Grand, chilly and a little too fond of its own silences, but the craft is hard to argue with.",
            ),
            critic(
                4,
                name: "Amir Halloran",
                publication: "Matinee Weekly",
                verdict: .fresh,
                "The rare blockbuster that trusts you to sit still and look.",
            ),
        ]

        private static func review(
            _ number: Int,
            author: String,
            daysAgo: Double,
            rating: Int,
            _ message: String,
            hasSpoilers: Bool = false,
            reactions: ReviewReactions = ReviewReactions(),
            commentCount: Int = 0,
        ) -> MediaReview {
            MediaReview(
                id: "demo-review-\(number)",
                source: .community,
                author: ReviewAuthor(id: "demo-user-\(number)", name: author),
                date: date(daysAgo: daysAgo),
                rating: UserRating(value: rating),
                message: message,
                hasSpoilers: hasSpoilers,
                reactions: reactions,
                commentCount: commentCount,
            )
        }

        private static func critic(
            _ number: Int,
            name: String,
            publication: String,
            verdict: MediaReview.Verdict,
            _ message: String,
        ) -> MediaReview {
            MediaReview(
                id: "demo-critic-\(number)",
                source: .critic,
                author: ReviewAuthor(id: nil, name: name),
                publication: publication,
                verdict: verdict,
                message: message,
                link: URL(string: "https://example.com/review/\(number)"),
            )
        }

        private static func date(daysAgo: Double) -> Date {
            Date.now.addingTimeInterval(-daysAgo * 24 * 60 * 60)
        }
    }
#endif
