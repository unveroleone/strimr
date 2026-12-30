import SwiftUI

#if !os(tvOS)
    /// One review in full, with its reactions and comments. Spoilers show right away: opening the review was the choice
    /// to read them.
    struct ReviewDetailView: View {
        @Environment(\.dismiss) private var dismiss
        @State private var viewModel: ReviewDetailViewModel
        @State private var moderation: ReviewModeration
        @State private var isConfirmingDiscard = false

        init(review: MediaReview, reviews: MediaReviewsViewModel) {
            let viewModel = ReviewDetailViewModel(review: review, reviews: reviews)
            _viewModel = State(initialValue: viewModel)
            _moderation = State(initialValue: ReviewModeration(viewModel: viewModel))
        }

        private var hasDraft: Bool {
            !viewModel.trimmedDraft.isEmpty
        }

        var body: some View {
            NavigationStack {
                content
                    .navigationTitle("reviews.detail.title")
                #if os(iOS)
                    .navigationBarTitleDisplayMode(.inline)
                #endif
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("common.actions.close") {
                                if hasDraft {
                                    isConfirmingDiscard = true
                                } else {
                                    dismiss()
                                }
                            }
                        }
                        if viewModel.canInteract, !viewModel.review.isMine {
                            ToolbarItem(placement: .primaryAction) {
                                Menu {
                                    ReviewModerationMenuItems(
                                        moderation: moderation,
                                        author: viewModel.review.author,
                                    )
                                } label: {
                                    Label("common.actions.more", systemImage: "ellipsis")
                                }
                            }
                        }
                    }
                    .reviewModeration(moderation, onBlockedAuthor: { dismiss() })
                    .discardCommentAlert(isPresented: $isConfirmingDiscard) { dismiss() }
            }
            .interactiveDismissDisabled(hasDraft)
            #if os(macOS)
                .frame(
                    minWidth: 480,
                    idealWidth: viewModel.supportsDiscussion ? 920 : 560,
                    minHeight: 420,
                    idealHeight: viewModel.supportsDiscussion ? 640 : 480,
                )
            #else
                .presentationDetents(viewModel.supportsDiscussion ? [.large] : [.medium, .large])
                .reviewDiscussionSizing(isWide: viewModel.supportsDiscussion)
            #endif
        }

        @ViewBuilder
        private var content: some View {
            if viewModel.supportsDiscussion {
                ReviewDiscussionLayout(viewModel: viewModel, moderation: moderation)
                    .task { await viewModel.loadCommentsIfNeeded() }
            } else {
                ScrollView {
                    ReviewContent(review: viewModel.review)
                        .padding(20)
                }
            }
        }
    }

    #if os(iOS)
        private extension View {
            /// A page beside which the comments fit on iPad; a critic's excerpt keeps the smaller form.
            @ViewBuilder
            func reviewDiscussionSizing(isWide: Bool) -> some View {
                if isWide {
                    presentationSizing(.page)
                } else {
                    presentationSizing(.form)
                }
            }
        }
    #endif

    /// The review beside its comments where there is room, above them otherwise.
    private struct ReviewDiscussionLayout: View {
        private static let minTwoColumnWidth: CGFloat = 680

        @Environment(\.dynamicTypeSize) private var dynamicTypeSize
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var sentCommentID: ReviewComment.ID?
        let viewModel: ReviewDetailViewModel
        let moderation: ReviewModeration

        var body: some View {
            GeometryReader { geometry in
                if geometry.size.width >= Self.minTwoColumnWidth, !dynamicTypeSize.isAccessibilitySize {
                    HStack(spacing: 0) {
                        ScrollView {
                            review.padding(24)
                        }
                        Divider()
                        commentScroller {
                            comments.padding(24)
                        }
                    }
                } else {
                    commentScroller {
                        VStack(alignment: .leading, spacing: 24) {
                            review
                            Divider()
                            comments
                        }
                        .padding(20)
                    }
                }
            }
        }

        private var review: some View {
            VStack(alignment: .leading, spacing: 24) {
                ReviewContent(review: viewModel.review)
                ReviewReactionBar(viewModel: viewModel)
            }
        }

        private var comments: some View {
            ReviewCommentsList(viewModel: viewModel, moderation: moderation)
        }

        private func commentScroller(@ViewBuilder content: @escaping () -> some View) -> some View {
            ScrollViewReader { proxy in
                ScrollView {
                    content()
                }
                #if os(iOS)
                .scrollDismissesKeyboard(.interactively)
                #endif
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if viewModel.canInteract {
                        ReviewCommentComposer(viewModel: viewModel) { sentCommentID = $0 }
                    }
                }
                // Once the new comment is part of the list: before that there is nothing to scroll to.
                .onChange(of: sentCommentID) { _, sentID in
                    guard let sentID else { return }
                    withAnimation(Motion.animation(Motion.panel, reduceMotion: reduceMotion)) {
                        proxy.scrollTo(sentID, anchor: .bottom)
                    }
                }
            }
        }
    }
#endif
