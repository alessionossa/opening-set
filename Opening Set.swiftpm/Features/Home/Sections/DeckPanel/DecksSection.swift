import SwiftUI

struct DecksSection: View {
    @Environment(\.homeWorkspaceLayoutProfile) private var layoutProfile

    enum PresentationStyle {
        case embedded
        case fullscreen
    }

    let deckViewModels: [DeckPanelViewModel]
    let mixerViewModel: MixerPanelViewModel
    let bundledSources: [BundledTrackSource]
    var showsAdvancedInfoControls: Bool = true
    var presentationStyle: PresentationStyle = .embedded

    var body: some View {
#if DEBUG
        if SwiftUIDebugOptions.printViewChanges {
            let _ = Self._printChanges()
        }
#endif
        let orderedDeckViewModels = deckViewModels.sorted { lhs, rhs in
            lhs.deckID.rawValue < rhs.deckID.rawValue
        }
        GeometryReader { geometry in
            let useWideWorkspaceLayout = shouldUseWideWorkspaceLayout(
                deckCount: orderedDeckViewModels.count,
                availableWidth: geometry.size.width
            )
            let mixerWidth = resolvedMixerWidth(for: geometry.size.width)

            VStack(alignment: .leading, spacing: presentationStyle == .embedded ? layoutProfile.deckSectionSpacing : 0) {
                if presentationStyle == .embedded {
                    Text("DJ Workspace")
                        .font(.title3.weight(.semibold))
                }

                VStack(spacing: 0) {
                    DJBeatAlignmentStrip(deckViewModels: orderedDeckViewModels)
                        .padding(.bottom, layoutProfile.scaled(2, minimum: 1))

                    if useWideWorkspaceLayout, orderedDeckViewModels.count == 2 {
                        wideWorkspaceRow(
                            deckViewModels: orderedDeckViewModels,
                            mixerWidth: mixerWidth
                        )
                    } else {
                        VStack(spacing: 0) {
                            ForEach(Array(orderedDeckViewModels.enumerated()), id: \.element.deckID) { index, deckViewModel in
                                deckPanel(for: deckViewModel)

                                if index < orderedDeckViewModels.count - 1 {
                                    horizontalControllerDivider
                                }
                            }

                            horizontalControllerDivider

                            MixerSection(
                                viewModel: mixerViewModel,
                                embeddedInController: true
                            )
                        }
                    }
                }
                .padding(shellContentPadding)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(controllerShell)
                .environment(\.colorScheme, .dark)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private var verticalControllerDivider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.15))
            .frame(width: 1)
            .padding(.vertical, layoutProfile.scaled(6, minimum: 3))
    }

    private var horizontalControllerDivider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.15))
            .frame(height: 1)
            .padding(.horizontal, layoutProfile.scaled(6, minimum: 3))
    }

    @ViewBuilder
    private var controllerShell: some View {
        if presentationStyle == .fullscreen {
            Rectangle()
                .fill(controllerGradient)
        } else {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(controllerGradient)
                .overlay {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(Color.white.opacity(0.14), lineWidth: 1)
                }
        }
    }

    private var controllerGradient: LinearGradient {
        LinearGradient(
            colors: [
                Color.black.opacity(0.94),
                Color.black.opacity(0.82)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    private var shellContentPadding: CGFloat {
        if presentationStyle == .fullscreen {
            return layoutProfile.shellContentPadding
        }

        return max(6, layoutProfile.shellContentPadding + 2)
    }

    private func shouldUseWideWorkspaceLayout(deckCount: Int, availableWidth: CGFloat) -> Bool {
        guard deckCount == 2 else {
            return false
        }

        if layoutProfile.prefersHorizontalDeckLayout {
            return true
        }

        let dividerWidth: CGFloat = 1
        let requiredDeckMixerWidth =
            (layoutProfile.minimumDeckPanelWidth * 2) +
            layoutProfile.mixerMinWidth +
            (dividerWidth * 2)
        let availableContentWidth = max(0, availableWidth - (shellContentPadding * 2))

        return availableContentWidth >= requiredDeckMixerWidth
    }

    private func resolvedMixerWidth(for availableWidth: CGFloat) -> CGFloat {
        let preferredWidth = availableWidth * layoutProfile.mixerPreferredWidthRatio
        return min(max(preferredWidth, layoutProfile.mixerMinWidth), layoutProfile.mixerMaxWidth)
    }

    private func wideWorkspaceRow(
        deckViewModels: [DeckPanelViewModel],
        mixerWidth: CGFloat
    ) -> some View {
        HStack(spacing: 0) {
            deckPanel(for: deckViewModels[0])
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            verticalControllerDivider

            MixerSection(
                viewModel: mixerViewModel,
                embeddedInController: true
            )
            .frame(width: mixerWidth)
            .frame(maxHeight: .infinity, alignment: .top)

            verticalControllerDivider

            deckPanel(for: deckViewModels[1])
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    @ViewBuilder
    private func deckPanel(for deckViewModel: DeckPanelViewModel) -> some View {
        DeckPanelView(
            viewModel: deckViewModel,
            bundledSources: bundledSources,
            showsAdvancedInfoControl: showsAdvancedInfoControls,
            embeddedInController: true
        )
    }
}

#Preview("Decks Section") {
    let homeFeatureContainer = HomeFeatureContainer.fixture(.beatmatchReady)

    return DecksSection(
        deckViewModels: homeFeatureContainer.deckViewModels,
        mixerViewModel: homeFeatureContainer.mixerViewModel,
        bundledSources: homeFeatureContainer.bundledTrackSources
    )
    .frame(height: 760)
}

#Preview("Decks Section - Fullscreen Surface") {
    let homeFeatureContainer = HomeFeatureContainer.fixture(.beatmatchReady)

    return DecksSection(
        deckViewModels: homeFeatureContainer.deckViewModels,
        mixerViewModel: homeFeatureContainer.mixerViewModel,
        bundledSources: homeFeatureContainer.bundledTrackSources,
        presentationStyle: .fullscreen
    )
    .frame(width: 1366, height: 900)
}

#Preview("Decks Section - iPad Landscape 1024x768") {
    let homeFeatureContainer = HomeFeatureContainer.fixture(.beatmatchReady)

    return DecksSection(
        deckViewModels: homeFeatureContainer.deckViewModels,
        mixerViewModel: homeFeatureContainer.mixerViewModel,
        bundledSources: homeFeatureContainer.bundledTrackSources,
        presentationStyle: .fullscreen
    )
    .previewLayout(.fixed(width: 1024, height: 768))
    .environment(\.homeWorkspaceLayoutProfile, HomeWorkspaceLayoutProfile(size: CGSize(width: 1024, height: 768)))
}
