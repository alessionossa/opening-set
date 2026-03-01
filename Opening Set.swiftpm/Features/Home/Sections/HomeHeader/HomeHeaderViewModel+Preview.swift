#if DEBUG
import Foundation

extension HomeHeaderViewModel {
    static func fixture(
        _ scenario: LessonFixtureScenario = .beatmatchReady,
        engineErrorMessage: String? = nil
    ) -> HomeHeaderViewModel {
        let source = HomeFeatureContainer.fixture(
            scenario,
            engineErrorMessage: engineErrorMessage
        ).headerViewModel

        return HomeHeaderViewModel(
            currentStepTitle: source.currentStepTitle,
            gateStatus: source.gateStatus,
            missingRequirements: source.missingRequirements,
            engineErrorMessage: engineErrorMessage
        )
    }
}
#endif
