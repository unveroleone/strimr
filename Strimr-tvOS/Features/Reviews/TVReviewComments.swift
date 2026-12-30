import SwiftUI

/// The comments beside an opened review, with the field for a new one under them.
struct TVReviewCommentsColumn: View {
    @Bindable var viewModel: ReviewDetailViewModel
    let moderation: ReviewModeration

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            ReviewCommentsTitle(count: viewModel.commentCount)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    ForEach(viewModel.comments) { comment in
                        TVReviewCommentRow(
                            comment: comment,
                            moderation: viewModel.canInteract ? moderation : nil,
                        )
                        .onAppear {
                            guard comment.id == viewModel.comments.last?.id,
                                  !viewModel.commentsFailedToLoad
                            else { return }
                            Task { await viewModel.loadMoreComments() }
                        }
                    }
                    ReviewCommentsFooter(viewModel: viewModel)
                }
            }
            .scrollIndicators(.hidden)
            .focusSection()

            if viewModel.canInteract {
                composer
                    .focusSection()
            }
        }
    }

    private var composer: some View {
        VStack(alignment: .trailing, spacing: 12) {
            HStack(spacing: 24) {
                // Select opens the system keyboard, which hands the text back to this field.
                TextField("reviews.comment.placeholder", text: $viewModel.draft)
                Button {
                    Task { await viewModel.sendComment() }
                } label: {
                    if viewModel.isSendingComment {
                        ProgressView()
                    } else {
                        Image(systemName: "arrow.up")
                    }
                }
                .actionButtonStyle(.secondary)
                .disabled(!viewModel.canSendComment)
                .accessibilityLabel(Text("reviews.comment.send"))
            }
            ReviewCommentCounter(length: viewModel.commentLength)
        }
    }
}

/// A comment that takes the focus, so the remote scrolls the list. Select opens what can be done with it.
private struct TVReviewCommentRow: View {
    let comment: ReviewComment
    /// Nil when the comments can only be read.
    let moderation: ReviewModeration?

    @FocusState private var isFocused: Bool

    var body: some View {
        if let moderation {
            Menu {
                ReviewCommentMenuItems(moderation: moderation, comment: comment)
            } label: {
                label
            }
            .buttonStyle(TVReviewCommentButtonStyle())
        } else {
            label
                .modifier(TVReviewCommentSurface(isFocused: isFocused))
                .focusable()
                .focused($isFocused)
                .focusEffectDisabled()
        }
    }

    private var label: some View {
        ReviewCommentLabel(comment: comment) { EmptyView() }
            .accessibilityElement(children: .combine)
    }
}

private struct TVReviewCommentButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Row(configuration: configuration)
    }

    private struct Row: View {
        @Environment(\.isFocused) private var isFocused
        let configuration: Configuration

        var body: some View {
            configuration.label
                .modifier(TVReviewCommentSurface(isFocused: isFocused))
                .opacity(configuration.isPressed ? 0.7 : 1)
        }
    }
}

/// Lightens instead of growing: a row fills the width of its column.
private struct TVReviewCommentSurface: ViewModifier {
    let isFocused: Bool

    func body(content: Content) -> some View {
        content
            .padding(20)
            .background(
                isFocused ? Color.white.opacity(0.26) : .surfaceSubtle,
                in: RoundedRectangle(cornerRadius: LayoutMetrics.tileCornerRadius, style: .continuous),
            )
            .animation(Motion.focus, value: isFocused)
    }
}
