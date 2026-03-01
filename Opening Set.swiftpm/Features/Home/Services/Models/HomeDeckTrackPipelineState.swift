import Foundation

struct HomeDeckTrackPipelineState: Equatable, Sendable {
    var deckID: DeckID
    var trackLoadState: DeckTrackLoadState
    var trackAnalysisState: DeckTrackAnalysisState

    static func idle(deckID: DeckID) -> HomeDeckTrackPipelineState {
        HomeDeckTrackPipelineState(
            deckID: deckID,
            trackLoadState: .idle,
            trackAnalysisState: .idle
        )
    }
}
