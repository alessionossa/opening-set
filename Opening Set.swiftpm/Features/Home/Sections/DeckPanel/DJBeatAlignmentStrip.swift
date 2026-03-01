import SwiftUI

struct DJBeatAlignmentStrip: View {
    @Environment(\.homeWorkspaceLayoutProfile) private var layoutProfile

    let deckViewModels: [DeckPanelViewModel]

    var body: some View {
#if DEBUG
        if SwiftUIDebugOptions.printViewChanges {
            let _ = Self._printChanges()
        }
#endif
        VStack(spacing: layoutProfile.scaled(6, minimum: 3)) {
            ForEach(orderedDeckViewModels, id: \.deckID) { deckViewModel in
                BeatAlignmentLane(deckViewModel: deckViewModel)
            }
        }
        .padding(layoutProfile.scaled(8, minimum: 4))
        .background(
            RoundedRectangle(cornerRadius: layoutProfile.scaled(12, minimum: 8), style: .continuous)
                .fill(Color.black.opacity(0.48))
        )
        .overlay {
            RoundedRectangle(cornerRadius: layoutProfile.scaled(12, minimum: 8), style: .continuous)
                .stroke(Color.white.opacity(0.12), lineWidth: 1)
        }
    }

    private var orderedDeckViewModels: [DeckPanelViewModel] {
        deckViewModels.sorted { lhs, rhs in
            lhs.deckID.rawValue < rhs.deckID.rawValue
        }
    }
}

private struct BeatAlignmentLane: View {
    @Environment(\.homeWorkspaceLayoutProfile) private var layoutProfile

    let deckViewModel: DeckPanelViewModel

    private var accentColor: Color {
        DJTheme.accent(for: deckViewModel.deckID)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            WaveformDeckView(
                viewModel: deckViewModel.waveformViewModel,
                presentation: .zoomOnly,
                showsSectionTitle: false,
                managesRenderLifecycle: false
            )

            Text(deckViewModel.deckID.title)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(Color.black.opacity(0.75))
                .padding(.horizontal, layoutProfile.scaled(8, minimum: 5))
                .padding(.vertical, layoutProfile.scaled(4, minimum: 2))
                .background(
                    Capsule(style: .continuous)
                        .fill(accentColor.opacity(0.92))
                )
                .padding(layoutProfile.scaled(8, minimum: 4))
        }
    }
}

#Preview("Beat Alignment Strip") {
    let homeFeatureContainer = HomeFeatureContainer.fixture(.beatmatchReady)

    return DJBeatAlignmentStrip(deckViewModels: homeFeatureContainer.deckViewModels)
        .padding()
        .background(Color(red: 0.08, green: 0.08, blue: 0.1))
}
