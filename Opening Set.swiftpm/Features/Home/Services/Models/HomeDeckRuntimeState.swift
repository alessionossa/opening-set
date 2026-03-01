import Foundation

struct HomeDeckRuntimeState: Equatable, Sendable {
    var deckID: DeckID
    var deckState: DeckState
    var channelState: MixerChannelState
    var crossfader: Double
    var isSyncEnabled: Bool
    var isSynced: Bool = false
}
