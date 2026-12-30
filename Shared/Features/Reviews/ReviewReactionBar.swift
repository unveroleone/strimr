import SwiftUI

extension ReviewReaction {
    var title: LocalizedStringResource {
        switch self {
        case .like: "reviews.reaction.like"
        case .dislike: "reviews.reaction.dislike"
        case .love: "reviews.reaction.love"
        case .laugh: "reviews.reaction.laugh"
        case .applaud: "reviews.reaction.applaud"
        case .question: "reviews.reaction.question"
        }
    }

    var systemImage: String {
        switch self {
        case .like: "hand.thumbsup.fill"
        case .dislike: "hand.thumbsdown.fill"
        case .love: "heart.fill"
        case .laugh: "face.smiling.inverse"
        case .applaud: "hands.clap.fill"
        case .question: "questionmark"
        }
    }
}

/// The reactions a review got and, for a profile that can react, the buttons to choose its own.
struct ReviewReactionBar: View {
    let viewModel: ReviewDetailViewModel
    /// Takes the focus of the first button on tvOS.
    var startFocus: FocusState<Bool>.Binding?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let countLabel = viewModel.review.reactions.countLabel {
                ReviewReactionSummary(kinds: viewModel.review.reactions.kinds, countLabel: countLabel)
            }
            if viewModel.canInteract {
                #if os(tvOS)
                    HStack(spacing: 20) { buttons(ReviewReaction.allCases[...]) }
                        .focusSection()
                #else
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) { buttons(ReviewReaction.allCases[...]) }
                        // Two rows for the largest text sizes.
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) { buttons(ReviewReaction.allCases.prefix(3)) }
                            HStack(spacing: 8) { buttons(ReviewReaction.allCases.dropFirst(3)) }
                        }
                    }
                    .sensoryFeedback(.selection, trigger: viewModel.review.reactions.mine)
                #endif
            }
        }
    }

    private func buttons(_ reactions: ArraySlice<ReviewReaction>) -> some View {
        ForEach(reactions, id: \.self) { reaction in
            if reaction == ReviewReaction.allCases.first, let startFocus {
                button(reaction).focused(startFocus)
            } else {
                button(reaction)
            }
        }
    }

    private func button(_ reaction: ReviewReaction) -> some View {
        let isSelected = viewModel.review.reactions.mine == reaction
        return Button { viewModel.toggleReaction(reaction) } label: {
            Image(systemName: reaction.systemImage)
        }
        .buttonStyle(ReviewReactionButtonStyle(isSelected: isSelected))
        .accessibilityLabel(Text(reaction.title))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        #if os(macOS)
            .help(Text(reaction.title))
        #endif
    }
}

/// The kinds of reactions a review got and how many there are.
private struct ReviewReactionSummary: View {
    let kinds: [ReviewReaction]
    let countLabel: String

    var body: some View {
        HStack(spacing: 6) {
            ForEach(kinds, id: \.self) { kind in
                Image(systemName: kind.systemImage)
            }
            Text(verbatim: countLabel)
                .monospacedDigit()
        }
        .font(.facts)
        .foregroundStyle(.textSecondary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("reviews.reactions.total \(countLabel)"))
    }
}

private struct ReviewReactionButtonStyle: ButtonStyle {
    let isSelected: Bool

    func makeBody(configuration: Configuration) -> some View {
        Reaction(isSelected: isSelected, configuration: configuration)
    }

    private struct Reaction: View {
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        #if os(tvOS)
            @Environment(\.isFocused) private var isFocused
            private let size: CGFloat = 76
        #else
            private let isFocused = false
            @ScaledMetric(relativeTo: .body) private var size: CGFloat = 44
        #endif

        let isSelected: Bool
        let configuration: Configuration

        var body: some View {
            configuration.label
                .font(.system(size: size * 0.42))
                .foregroundStyle(.textPrimary)
                .frame(width: size, height: size)
                .background(background, in: Circle())
                .overlay {
                    // The accent is taken by the own reaction, so focus on it shows as a ring.
                    if isFocused, isSelected {
                        Circle().strokeBorder(.white, lineWidth: 4)
                    }
                }
                .contentShape(Circle())
                .opacity(configuration.isPressed ? 0.7 : 1)
                .scaleEffect(isFocused && !reduceMotion ? CardFocusStyle.focusedScale : 1)
                .animation(Motion.animation(Motion.focus, reduceMotion: reduceMotion), value: isFocused)
                .animation(Motion.crossfade, value: isSelected)
            #if os(macOS)
                .hoverLift()
            #endif
        }

        private var background: Color {
            if isSelected {
                return .selectionAccent
            }
            return isFocused ? .white.opacity(0.35) : .surfaceRaised
        }
    }
}
