#if DEBUG
extension AppContainer {
    static func preview(scenario: LessonFixtureScenario = .introStart) -> AppContainer {
        AppContainer(
            lessonBootstrapProvider: PreviewLessonBootstrapProvider(scenario: scenario),
            audioEngineProvider: MockAudioEngineProvider(),
            trackLoaderProvider: MockTrackLoadingProvider(),
            trackTimingAnalysisProvider: MockTrackTimingAnalysisProvider(),
            waveformDataProvider: MockWaveformDataProvider(),
            homeFeatureContainerProvider: PreviewHomeFeatureContainerProvider()
        )
    }
}

private struct MockAudioEngineProvider: AudioEngineProviding {
    func makeAudioEngine(seedSnapshot: AudioEngineSnapshot) -> any TwoDeckAudioEngine {
        MockTwoDeckAudioEngine(seedSnapshot: seedSnapshot)
    }
}

private struct MockTrackLoadingProvider: TrackLoadingProviding {
    func makeTrackLoader() -> any TrackLoading {
        FixtureTrackLoader()
    }
}

private struct MockTrackTimingAnalysisProvider: TrackTimingAnalysisProviding {
    func makeTrackTimingAnalyzer() -> any TrackTimingAnalyzing {
        FixtureTrackTimingAnalysisService()
    }
}

private struct MockWaveformDataProvider: WaveformDataProviding {
    func makeWaveformDataAnalyzer() -> any WaveformDataAnalyzing {
        FixtureWaveformDataService()
    }
}

private struct PreviewLessonBootstrapProvider: LessonBootstrapProviding {
    var scenario: LessonFixtureScenario

    init(scenario: LessonFixtureScenario = .introStart) {
        self.scenario = scenario
    }

    func makeInitialSnapshot() -> LessonStateSnapshot {
        LessonFixtures.snapshot(for: scenario)
    }

    func makeStepContracts() -> [LessonStepContract] {
        LessonFixtures.stepContracts
    }
}

private struct PreviewHomeFeatureContainerProvider: HomeFeatureContainerProviding {
    func makeHomeFeatureContainer(container: AppContainer) -> HomeFeatureContainer {
        HomeFeatureContainer(container: container)
    }
}
#endif
