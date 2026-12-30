import SwiftUI

/// One review in full, with its reactions on the left and the comments on the right. Spoilers show right away: opening
/// the review was the choice to read them.
struct ReviewDetailView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var viewModel: ReviewDetailViewModel
    @State private var moderation: ReviewModeration
    @State private var isConfirmingDiscard = false
    @FocusState private var isStartFocused: Bool

    init(review: MediaReview, reviews: MediaReviewsViewModel) {
        let viewModel = ReviewDetailViewModel(review: review, reviews: reviews)
        _viewModel = State(initialValue: viewModel)
        _moderation = State(initialValue: ReviewModeration(viewModel: viewModel))
    }

    var body: some View {
        HStack(alignment: .top, spacing: 80) {
            VStack(alignment: .leading, spacing: 40) {
                ReviewDetailHeader(review: viewModel.review)
                ReviewReadingText(text: viewModel.review.message)
                if viewModel.supportsDiscussion {
                    ReviewReactionBar(viewModel: viewModel, startFocus: $isStartFocused)
                }
                actions
            }
            .frame(maxWidth: viewModel.supportsDiscussion ? 880 : 1200, maxHeight: .infinity, alignment: .leading)
            .focusSection()

            if viewModel.supportsDiscussion {
                TVReviewCommentsColumn(viewModel: viewModel, moderation: moderation)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .focusSection()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.vertical, 40)
        .defaultFocus($isStartFocused, true)
        .task { await viewModel.loadCommentsIfNeeded() }
        .onExitCommand {
            if viewModel.trimmedDraft.isEmpty {
                dismiss()
            } else {
                isConfirmingDiscard = true
            }
        }
        .reviewModeration(moderation, onBlockedAuthor: { dismiss() })
        .discardCommentAlert(isPresented: $isConfirmingDiscard) { dismiss() }
    }

    @ViewBuilder
    private var actions: some View {
        if !viewModel.canInteract {
            // Nothing else is sure to take the focus on a page that can only be read.
            Button("common.actions.done") { dismiss() }
                .actionButtonStyle(.primary)
                .focused($isStartFocused)
        } else if !viewModel.review.isMine {
            Menu {
                ReviewModerationMenuItems(moderation: moderation, author: viewModel.review.author)
            } label: {
                Label("common.actions.more", systemImage: "ellipsis")
            }
            .actionButtonStyle(.secondary)
        }
    }
}

/// The text of a review. One too long for the space turns into pieces that take focus, so the remote scrolls it.
struct ReviewReadingText: View {
    let text: String

    var body: some View {
        ViewThatFits(in: .vertical) {
            Text(verbatim: text)
                .reviewReadingStyle()
                .fixedSize(horizontal: false, vertical: true)

            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(ReviewTextChunks.split(text).enumerated()), id: \.offset) { _, chunk in
                        ReviewTextChunk(text: chunk)
                    }
                }
            }
            .scrollIndicators(.hidden)
            // Lines the text up with the header; the highlight of a piece reaches past it.
            .padding(.horizontal, -ReviewTextChunk.highlightInset)
            .focusSection()
        }
    }
}

private struct ReviewTextChunk: View {
    static let highlightInset: CGFloat = 20

    @FocusState private var isFocused: Bool
    let text: String

    var body: some View {
        Text(verbatim: text)
            .reviewReadingStyle()
            .padding(.horizontal, Self.highlightInset)
            .padding(.vertical, 12)
            .background(
                isFocused ? Color.surfaceSubtle : .clear,
                in: RoundedRectangle(cornerRadius: LayoutMetrics.tileCornerRadius, style: .continuous),
            )
            .animation(Motion.focus, value: isFocused)
            .focusable()
            .focused($isFocused)
            .focusEffectDisabled()
    }
}

private extension View {
    func reviewReadingStyle() -> some View {
        font(.system(size: 30))
            .foregroundStyle(.textPrimary.opacity(0.9))
            .lineSpacing(8)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
