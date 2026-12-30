import SwiftUI

/// "3 comments", or just "Comments" without any.
struct ReviewCommentsTitle: View {
    let count: Int

    var body: some View {
        Group {
            if count > 0 {
                Text("reviews.comments.count \(count)")
            } else {
                Text("reviews.comments.title")
            }
        }
        .font(.sectionTitle)
        .foregroundStyle(.textPrimary)
        .accessibilityAddTraits(.isHeader)
    }
}

/// Avatar, name and date of a comment beside its text.
struct ReviewCommentLabel<Accessory: View>: View {
    @ScaledMetric(relativeTo: .subheadline) private var avatarSize = ReviewMetrics.commentAvatarSize
    let comment: ReviewComment
    @ViewBuilder let accessory: Accessory

    var body: some View {
        HStack(alignment: .top, spacing: ReviewMetrics.avatarSpacing) {
            ReviewAvatar(author: comment.author, size: min(avatarSize, ReviewMetrics.maxAvatarSize))
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: comment.author.name)
                            .font(.cardTitle)
                            .foregroundStyle(.textPrimary)
                        if let date = comment.date {
                            Text(verbatim: ReviewDateFormat.string(for: date))
                                .font(.cardMetadata)
                                .foregroundStyle(.textSecondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                    accessory
                }
                Text(verbatim: comment.message)
                    .font(.reviewComment)
                    .foregroundStyle(.textPrimary.opacity(0.9))
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                #if !os(tvOS)
                    .textSelection(.enabled)
                #endif
            }
        }
    }
}

private extension Font {
    static var reviewComment: Font {
        #if os(tvOS)
            .bodyText
        #else
            .subheadline
        #endif
    }
}

/// What ends the list of comments: the next page, a failure to retry, or that there are none.
struct ReviewCommentsFooter: View {
    let viewModel: ReviewDetailViewModel

    var body: some View {
        if viewModel.isLoadingComments {
            ProgressView()
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
        } else if viewModel.commentsFailedToLoad {
            VStack(alignment: .leading, spacing: 12) {
                Text("reviews.comments.error")
                    .font(.facts)
                    .foregroundStyle(.textSecondary)
                loadButton("common.actions.retry")
            }
        } else if viewModel.hasMoreComments {
            loadButton("reviews.comments.more")
        } else if viewModel.comments.isEmpty {
            Text("reviews.comments.empty")
                .font(.facts)
                .foregroundStyle(.textSecondary)
        }
    }

    private func loadButton(_ title: LocalizedStringKey) -> some View {
        Button(title) {
            Task { await viewModel.loadMoreComments() }
        }
        .actionButtonStyle(.secondary)
        .controlSize(.small)
    }
}

/// How much room is left, once it gets scarce.
struct ReviewCommentCounter: View {
    private static let warningThreshold = 40
    let length: Int

    private var remaining: Int {
        ReviewDetailViewModel.maxCommentLength - length
    }

    var body: some View {
        if remaining <= Self.warningThreshold {
            Text(verbatim: "\(length.formatted())/\(ReviewDetailViewModel.maxCommentLength.formatted())")
                .font(.cardMetadata.monospacedDigit().weight(remaining < 0 ? .semibold : .regular))
                .foregroundStyle(remaining < 0 ? Color(red: 1, green: 0.55, blue: 0.45) : .textSecondary)
                .accessibilityLabel(
                    remaining < 0
                        ? Text("reviews.comment.excess \(-remaining)")
                        : Text("reviews.comment.remaining \(remaining)"),
                )
        }
    }
}

extension View {
    /// Asks before a typed comment is thrown away.
    func discardCommentAlert(isPresented: Binding<Bool>, onDiscard: @escaping () -> Void) -> some View {
        alert("reviews.comment.discard.title", isPresented: isPresented) {
            Button("reviews.comment.discard.keep", role: .cancel) {}
            Button("reviews.comment.discard.confirm", role: .destructive, action: onDiscard)
        } message: {
            Text("reviews.comment.discard.message")
        }
    }
}

#if !os(tvOS)
    /// The comments of a review and what follows them.
    struct ReviewCommentsList: View {
        let viewModel: ReviewDetailViewModel
        let moderation: ReviewModeration

        var body: some View {
            LazyVStack(alignment: .leading, spacing: 20) {
                ReviewCommentsTitle(count: viewModel.commentCount)
                ForEach(viewModel.comments) { comment in
                    ReviewCommentLabel(comment: comment) {
                        if viewModel.canInteract {
                            menu(for: comment)
                        }
                    }
                    .onAppear {
                        guard comment.id == viewModel.comments.last?.id, !viewModel.commentsFailedToLoad else { return }
                        Task { await viewModel.loadMoreComments() }
                    }
                }
                ReviewCommentsFooter(viewModel: viewModel)
            }
        }

        private func menu(for comment: ReviewComment) -> some View {
            Menu {
                ReviewCommentMenuItems(moderation: moderation, comment: comment)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.facts)
                    .foregroundStyle(.textSecondary)
                    .frame(width: 44, height: 32, alignment: .trailing)
                    .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .accessibilityLabel(Text("common.actions.more"))
        }
    }

    /// The field for a new comment, under the comments. `onSent` gets the ID of the comment that went out.
    struct ReviewCommentComposer: View {
        @Bindable var viewModel: ReviewDetailViewModel
        let onSent: (ReviewComment.ID) -> Void
        @FocusState private var isFocused: Bool
        @ScaledMetric(relativeTo: .body) private var buttonSize: CGFloat = 40

        var body: some View {
            VStack(alignment: .trailing, spacing: 6) {
                HStack(alignment: .bottom, spacing: 8) {
                    TextField("reviews.comment.placeholder", text: $viewModel.draft, axis: .vertical)
                        .focused($isFocused)
                        .textFieldStyle(.plain)
                        .font(.bodyText)
                        .lineLimit(1 ... 5)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                        .background(.surfaceRaised, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    sendButton
                }
                ReviewCommentCounter(length: viewModel.commentLength)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.bar)
        }

        private var sendButton: some View {
            Button(action: send) {
                Group {
                    if viewModel.isSendingComment {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Image(systemName: "arrow.up")
                            .font(.system(size: min(buttonSize, 56) * 0.42, weight: .bold))
                            .foregroundStyle(viewModel.canSendComment ? Color.black : .textTertiary)
                    }
                }
                .frame(width: min(buttonSize, 56), height: min(buttonSize, 56))
                .background(viewModel.canSendComment ? Color.white : .surfaceRaised, in: Circle())
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(!viewModel.canSendComment)
            .keyboardShortcut(.return, modifiers: .command)
            .accessibilityLabel(Text("reviews.comment.send"))
        }

        private func send() {
            Task {
                let known = Set(viewModel.comments.map(\.id))
                await viewModel.sendComment()
                guard let sent = viewModel.comments.last, sent.isMine, !known.contains(sent.id) else { return }
                isFocused = false
                onSent(sent.id)
            }
        }
    }
#endif
