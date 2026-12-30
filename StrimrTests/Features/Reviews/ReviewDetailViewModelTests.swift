import Foundation
@testable import Strimr
import Testing

@MainActor
struct ReviewDetailViewModelTests {
    private let service = FakeReviewService()

    private func makeViewModel(
        reactions: ReviewReactions = ReviewReactions(),
        onChange: @escaping ((inout MediaReview) -> Void) -> Void = { _ in },
    ) -> ReviewDetailViewModel {
        var review = MediaReview.make(id: "1")
        review.reactions = reactions
        return ReviewDetailViewModel(review: review, service: service, onChange: onChange)
    }

    /// Lets a task that just started run until `condition` holds.
    private func wait(until condition: () -> Bool) async {
        for _ in 0 ..< 1000 where !condition() {
            await Task.yield()
        }
    }

    @Test func `a reaction that fails goes back to the last one`() async {
        service.onReaction = { _ in throw MediaReviewError.refused(message: "Too fast") }
        let before = ReviewReactions(mine: .like, countLabel: "3", kinds: [.like])
        let viewModel = makeViewModel(reactions: before)

        viewModel.toggleReaction(.love)
        #expect(viewModel.review.reactions.mine == .love)
        await viewModel.settleReactions()

        #expect(viewModel.review.reactions == before)
        #expect(viewModel.actionErrorMessage == "Too fast")
    }

    /// Taps like and then love, the second while the first is on its way. Returns what was sent while the first was on
    /// its way,
    /// and in the end.
    private func tapTwice(
        _ viewModel: ReviewDetailViewModel,
        loveFails: Bool = false,
        beforeFirstAnswer: () -> Void = {},
    ) async -> (meanwhile: [ReviewReaction?], sent: [ReviewReaction?]) {
        var sent: [ReviewReaction?] = []
        var isAnswered = false
        service.onReaction = { reaction in
            sent.append(reaction)
            while !isAnswered {
                await Task.yield()
            }
            if reaction == .love, loveFails {
                throw MediaReviewError.refused(message: "Too fast")
            }
            return ReviewReactions(mine: reaction, countLabel: "1")
        }

        viewModel.toggleReaction(.like)
        await wait { !sent.isEmpty }
        viewModel.toggleReaction(.love)
        await wait { sent.count > 1 }
        let meanwhile = sent
        beforeFirstAnswer()
        isAnswered = true
        await viewModel.settleReactions()
        return (meanwhile, sent)
    }

    @Test func `the last of two quick taps wins, one request at a time`() async {
        let viewModel = makeViewModel()

        let (meanwhile, sent) = await tapTwice(viewModel)

        #expect(meanwhile == [.like])
        #expect(sent == [.like, .love])
        #expect(viewModel.review.reactions == ReviewReactions(mine: .love, countLabel: "1"))
    }

    @Test func `the list only learns the reactions that went through`() async {
        var listed = MediaReview.make(id: "1")
        let viewModel = makeViewModel { change in change(&listed) }

        _ = await tapTwice(viewModel, loveFails: true)

        #expect(viewModel.review.reactions.mine == .like)
        #expect(listed.reactions.mine == .like)
    }

    @Test func `nothing goes out with another account than the review was opened with`() async {
        let viewModel = makeViewModel()
        viewModel.draft = "Written by the first account"

        let (_, sent) = await tapTwice(viewModel) { service.accountID = "someone else" }
        await viewModel.sendComment()

        #expect(sent == [.like])
        #expect(viewModel.review.reactions.mine == .like)
        #expect(!viewModel.canInteract)
        #expect(viewModel.actionErrorMessage == nil)
        #expect(!viewModel.draft.isEmpty)
    }

    @Test func `reactions stay in order when the review is opened again`() async {
        service.reviewPages = ["": ReviewPage(items: [.make(id: "1")], nextCursor: nil)]
        let reviews = MediaReviewsViewModel(
            media: .make(id: "1", server: ServerIdentity(provider: .plex, id: "server")),
            service: service,
        )
        await reviews.loadIfNeeded()
        var sent: [ReviewReaction?] = []
        var isAnswered = false
        service.onReaction = { reaction in
            sent.append(reaction)
            while reaction == .like, !isAnswered {
                await Task.yield()
            }
            return ReviewReactions(mine: reaction)
        }

        ReviewDetailViewModel(review: reviews.reviews[0], reviews: reviews).toggleReaction(.like)
        await wait { !sent.isEmpty }
        let reopened = ReviewDetailViewModel(review: reviews.reviews[0], reviews: reviews)
        reopened.toggleReaction(.love)
        await wait { sent.count > 1 }
        #expect(sent == [.like])
        isAnswered = true
        await reopened.settleReactions()

        #expect(sent == [.like, .love])
        #expect(reviews.reviews.first?.reactions.mine == .love)
    }

    @Test func `a deleted comment does not come back with a late page`() async {
        service.onComment = { message in
            var comment = ReviewComment.make(id: "new", message: message)
            comment.isMine = true
            return comment
        }
        let viewModel = makeViewModel()
        viewModel.draft = "Mine"
        await viewModel.sendComment()
        service.onComments = { _ in
            // Deleted while the page was on its way.
            await viewModel.deleteComment(viewModel.comments[0])
            return ReviewPage(items: [.make(id: "1"), .make(id: "new")], nextCursor: nil)
        }

        await viewModel.loadCommentsIfNeeded()

        #expect(viewModel.comments.map(\.id) == ["1"])
        #expect(viewModel.commentCount == 1)
    }

    @Test func `an emoji takes as much room as it does for Plex`() {
        let viewModel = makeViewModel()

        viewModel.draft = String(repeating: "\u{1F600}", count: 150)
        #expect(viewModel.commentLength == 300)
        #expect(viewModel.canSendComment)

        viewModel.draft += "!"
        #expect(!viewModel.canSendComment)
    }

    @Test func `a new comment stays behind older pages`() async {
        service.onComments = { cursor in
            cursor == nil
                ? ReviewPage(items: [.make(id: "1")], nextCursor: "a")
                : ReviewPage(items: [.make(id: "2"), .make(id: "new"), .make(id: "3")], nextCursor: nil)
        }
        service.onComment = { .make(id: "new", message: $0) }
        let viewModel = makeViewModel()
        await viewModel.loadCommentsIfNeeded()
        viewModel.draft = "Mine"

        await viewModel.sendComment()
        #expect(viewModel.comments.map(\.id) == ["1", "new"])

        await viewModel.loadMoreComments()
        #expect(viewModel.comments.map(\.id) == ["1", "2", "new", "3"])
    }

    @Test func `a draft typed while a comment is sent stays`() async {
        let viewModel = makeViewModel()
        service.onComment = { message in
            viewModel.draft = "Next"
            return .make(id: "new", message: message)
        }
        viewModel.draft = " First "

        await viewModel.sendComment()

        #expect(viewModel.comments.map(\.message) == ["First"])
        #expect(viewModel.review.commentCount == 1)
        #expect(viewModel.draft == "Next")
    }

    @Test func `a comment that fails keeps the draft`() async {
        let viewModel = makeViewModel()
        viewModel.draft = "First"

        await viewModel.sendComment()

        #expect(viewModel.comments.isEmpty)
        #expect(viewModel.draft == "First")
        #expect(viewModel.actionErrorMessage != nil)
    }

    @Test func `the comments of a blocked author vanish, from later pages too`() async {
        service.onComments = { cursor in
            cursor == nil
                ? ReviewPage(items: [.make(id: "1", authorID: "a"), .make(id: "2", authorID: "b")], nextCursor: "a")
                : ReviewPage(items: [.make(id: "3", authorID: "a"), .make(id: "4", authorID: "c")], nextCursor: nil)
        }
        let viewModel = makeViewModel()
        await viewModel.loadCommentsIfNeeded()
        #expect(viewModel.commentCount == viewModel.review.commentCount)

        let isBlocked = await viewModel.block(ReviewAuthor(id: "a", name: "Author"))
        await viewModel.loadMoreComments()

        #expect(isBlocked)
        #expect(viewModel.comments.map(\.id) == ["2", "4"])
        #expect(viewModel.commentCount == 2)
    }
}
