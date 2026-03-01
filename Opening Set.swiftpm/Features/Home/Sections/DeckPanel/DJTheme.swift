import SwiftUI

enum DJTheme {
    static let audibleEpsilon: Double = 0.000_1

    static func accent(for deckID: DeckID) -> Color {
        switch deckID {
        case .deckA:
            return Color(red: 0.36, green: 0.88, blue: 0.98)
        case .deckB:
            return Color(red: 0.98, green: 0.56, blue: 0.18)
        }
    }

    static func panelGradient(for deckID: DeckID) -> LinearGradient {
        let accent = accent(for: deckID)

        return LinearGradient(
            colors: [
                accent.opacity(0.2),
                Color.black.opacity(0.9)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    static func crossfaderContribution(for deckID: DeckID, crossfader: Double) -> Double {
        MixerState.crossfaderContribution(for: deckID, crossfader: crossfader)
    }

    static func isDeckAudible(
        deckID: DeckID,
        hasLoadedTrack: Bool,
        channelLevel: Double,
        crossfader: Double,
        epsilon: Double = audibleEpsilon
    ) -> Bool {
        guard hasLoadedTrack else {
            return false
        }

        let safeEpsilon = max(0, epsilon.isFinite ? epsilon : audibleEpsilon)
        let resolvedLevel = channelLevel.isFinite ? max(0, min(1, channelLevel)) : 0
        let contribution = crossfaderContribution(for: deckID, crossfader: crossfader)

        return resolvedLevel > safeEpsilon && contribution > safeEpsilon
    }
}
