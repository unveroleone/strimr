import Observation
import SwiftUI

/// The confirmations before something on an opened review is deleted, blocked or reported.
@MainActor
@Observable
final class ReviewModeration {
    let viewModel: ReviewDetailViewModel
    var isConfirmingDeletion = false
    var isConfirmingBlock = false
    var isChoosingReportReason = false
    private(set) var commentToDelete: ReviewComment?
    private(set) var authorToBlock: ReviewAuthor?
    /// Nil while the report is about the review itself.
    private(set) var reportedComment: ReviewComment?

    init(viewModel: ReviewDetailViewModel) {
        self.viewModel = viewModel
    }

    func confirmDeletion(of comment: ReviewComment) {
        commentToDelete = comment
        isConfirmingDeletion = true
    }

    func confirmBlock(of author: ReviewAuthor) {
        authorToBlock = author
        isConfirmingBlock = true
    }

    /// Asks for the reason once the provider named the ones it takes.
    func startReport(about comment: ReviewComment?) async {
        await viewModel.loadReportReasonsIfNeeded()
        guard !viewModel.reportReasons.isEmpty else {
            if viewModel.actionErrorMessage == nil {
                viewModel.actionErrorMessage = String(localized: "reviews.error.report")
            }
            return
        }
        reportedComment = comment
        isChoosingReportReason = true
    }
}

extension View {
    /// Presents the confirmations of `moderation` and the failures of its review. `onBlockedAuthor` runs once the
    /// review's own author is blocked, which leaves nothing to show.
    func reviewModeration(_ moderation: ReviewModeration, onBlockedAuthor: @escaping () -> Void) -> some View {
        modifier(ReviewModerationPresentation(moderation: moderation, onBlockedAuthor: onBlockedAuthor))
    }
}

private struct ReviewModerationPresentation: ViewModifier {
    @Environment(ToastCenter.self) private var toasts: ToastCenter?
    @Bindable var moderation: ReviewModeration
    let onBlockedAuthor: () -> Void

    private var viewModel: ReviewDetailViewModel {
        moderation.viewModel
    }

    func body(content: Content) -> some View {
        content
            .alert(
                "reviews.comment.delete.title",
                isPresented: $moderation.isConfirmingDeletion,
                presenting: moderation.commentToDelete,
            ) { comment in
                Button("common.actions.cancel", role: .cancel) {}
                Button("common.actions.delete", role: .destructive) {
                    Task { await viewModel.deleteComment(comment) }
                }
            } message: { _ in
                Text("reviews.comment.delete.message")
            }
            .alert(
                Text("reviews.block.title \(moderation.authorToBlock?.name ?? "")"),
                isPresented: $moderation.isConfirmingBlock,
                presenting: moderation.authorToBlock,
            ) { author in
                Button("common.actions.cancel", role: .cancel) {}
                Button("reviews.block.confirm", role: .destructive) { block(author) }
            } message: { _ in
                Text("reviews.block.message")
            }
            // No confirmation dialog: on iPad that is a popover, which would point at the middle of the page.
            .alert(
                moderation.reportedComment == nil ? "reviews.report.review.title" : "reviews.report.comment.title",
                isPresented: $moderation.isChoosingReportReason,
            ) {
                ForEach(viewModel.reportReasons) { reason in
                    Button(reason.title) { report(reason) }
                }
                Button("common.actions.cancel", role: .cancel) {}
            }
            .alert(
                "reviews.error.title",
                isPresented: Binding(
                    get: { viewModel.actionErrorMessage != nil },
                    set: {
                        if !$0 {
                            viewModel.actionErrorMessage = nil
                        }
                    },
                ),
            ) {
                Button("common.actions.done") {}
            } message: {
                Text(verbatim: viewModel.actionErrorMessage ?? "")
            }
    }

    private func block(_ author: ReviewAuthor) {
        Task {
            guard await viewModel.block(author), author.id == viewModel.review.author.id else { return }
            onBlockedAuthor()
        }
    }

    private func report(_ reason: ReviewReportReason) {
        let comment = moderation.reportedComment
        Task {
            guard await viewModel.report(comment, reason: reason) else { return }
            toasts?.show(Toast(style: .success, title: String(localized: "reviews.report.sent")))
        }
    }
}

/// Report and block, for a review or a comment of someone else.
struct ReviewModerationMenuItems: View {
    let moderation: ReviewModeration
    let author: ReviewAuthor
    var comment: ReviewComment?

    var body: some View {
        Button {
            Task { await moderation.startReport(about: comment) }
        } label: {
            Label("reviews.report.action", systemImage: "flag")
        }
        if author.id != nil {
            Button(role: .destructive) {
                moderation.confirmBlock(of: author)
            } label: {
                Label("reviews.block.action \(author.name)", systemImage: "hand.raised")
            }
        }
    }
}

/// What the active profile can do with a comment: delete its own, report or block someone else's.
struct ReviewCommentMenuItems: View {
    let moderation: ReviewModeration
    let comment: ReviewComment

    var body: some View {
        if comment.isMine {
            Button(role: .destructive) {
                moderation.confirmDeletion(of: comment)
            } label: {
                Label("common.actions.delete", systemImage: "trash")
            }
        } else {
            ReviewModerationMenuItems(moderation: moderation, author: comment.author, comment: comment)
        }
    }
}
