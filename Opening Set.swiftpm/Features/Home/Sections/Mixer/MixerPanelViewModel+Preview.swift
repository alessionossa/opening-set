#if DEBUG
import Foundation

extension MixerPanelViewModel {
    static func fixture(
        _ scenario: LessonFixtureScenario = .beatmatchReady
    ) -> MixerPanelViewModel {
        HomeFeatureContainer.fixture(scenario).mixerViewModel
    }
}
#endif
