import Foundation

struct HomeAudioState: Equatable, Sendable {
    var snapshot: AudioEngineSnapshot
    var engineErrorMessage: String?

    func deckState(for deckID: DeckID) -> DeckState {
        snapshot.deckState(for: deckID) ?? DeckState(deckID: deckID)
    }

    var mixerState: MixerState {
        snapshot.mixerState
    }
}
