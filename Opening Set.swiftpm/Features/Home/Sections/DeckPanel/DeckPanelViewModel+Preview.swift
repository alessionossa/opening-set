#if DEBUG
import Foundation

extension DeckPanelViewModel {
    static func fixture(
        _ scenario: LessonFixtureScenario = .beatmatchReady,
        deckID: DeckID = .deckA
    ) -> DeckPanelViewModel {
        let homeFeatureContainer = HomeFeatureContainer.fixture(scenario)

        if let deckViewModel = homeFeatureContainer.deckViewModels.first(where: { $0.deckID == deckID }) {
            return deckViewModel
        }

        return homeFeatureContainer.deckViewModels[0]
    }
}
#endif
