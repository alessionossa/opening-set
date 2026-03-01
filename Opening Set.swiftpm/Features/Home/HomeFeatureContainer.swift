import Foundation

@MainActor
struct HomeFeatureContainer {
    let homeViewModel: HomeViewModel
    let headerViewModel: HomeHeaderViewModel
    let deckViewModels: [DeckPanelViewModel]
    let mixerViewModel: MixerPanelViewModel
    let tickViewModel: EngineTickViewModel
    let bundledTrackSources: [BundledTrackSource]

    init(container: AppContainer) {
        self.init(
            snapshot: container.lessonBootstrapProvider.makeInitialSnapshot(),
            contracts: container.lessonBootstrapProvider.makeStepContracts(),
            audioEngine: container.audioEngine,
            bundledTrackCatalog: container.bundledTrackCatalog,
            trackLoader: container.trackLoader,
            trackTimingAnalyzer: container.trackTimingAnalyzer,
            waveformDataAnalyzer: container.waveformDataAnalyzer
        )
    }

    init(
        snapshot: LessonStateSnapshot,
        contracts: [LessonStepContract],
        audioEngine: any TwoDeckAudioEngine,
        bundledTrackCatalog: any BundledTrackCatalogProviding,
        trackLoader: any TrackLoading,
        trackTimingAnalyzer: any TrackTimingAnalyzing,
        waveformDataAnalyzer: any WaveformDataAnalyzing,
        gateEvaluator: any LessonGateEvaluating = DeterministicLessonGateEvaluator(),
        progressReducer: any LessonProgressReducing = DeterministicLessonProgressReducer()
    ) {
        let homeViewModel = HomeViewModel(
            snapshot: snapshot,
            contracts: contracts,
            audioEngine: audioEngine,
            bundledTrackCatalog: bundledTrackCatalog,
            trackLoader: trackLoader,
            trackTimingAnalyzer: trackTimingAnalyzer,
            gateEvaluator: gateEvaluator,
            progressReducer: progressReducer
        )

        self.homeViewModel = homeViewModel
        self.headerViewModel = HomeHeaderViewModel(
            lessonService: homeViewModel.lessonService,
            audioService: homeViewModel.audioService,
            trackPipelineService: homeViewModel.trackPipelineService
        )
        self.deckViewModels = DeckID.allCases.map { deckID in
            DeckPanelViewModel(
                deckID: deckID,
                audioService: homeViewModel.audioService,
                trackPipelineService: homeViewModel.trackPipelineService,
                waveformDataAnalyzer: waveformDataAnalyzer,
                onSeekToTime: { [audioService = homeViewModel.audioService] time in
                    await audioService.seek(deckID, to: time)
                }
            )
        }
        self.mixerViewModel = MixerPanelViewModel(audioService: homeViewModel.audioService)
        self.tickViewModel = EngineTickViewModel(audioService: homeViewModel.audioService)
        self.bundledTrackSources = homeViewModel.bundledTrackSources
    }
}

#if DEBUG
extension HomeFeatureContainer {
    static func fixture(
        _ scenario: LessonFixtureScenario,
        deckTrackLoadStateByDeckID: [DeckID: DeckTrackLoadState] = [:],
        deckTrackAnalysisStateByDeckID: [DeckID: DeckTrackAnalysisState] = [:],
        engineErrorMessage: String? = nil
    ) -> HomeFeatureContainer {
        let snapshot = LessonFixtures.snapshot(for: scenario)
        let container = HomeFeatureContainer(
            snapshot: snapshot,
            contracts: LessonFixtures.stepContracts,
            audioEngine: MockTwoDeckAudioEngine(seedSnapshot: AudioEngineSnapshot(lessonSnapshot: snapshot)),
            bundledTrackCatalog: DefaultBundledTrackCatalog(),
            trackLoader: FixtureTrackLoader(),
            trackTimingAnalyzer: FixtureTrackTimingAnalysisService(),
            waveformDataAnalyzer: FixtureWaveformDataService()
        )

        container.homeViewModel.trackPipelineService.debugApplyFixtureOverrides(
            deckTrackLoadStateByDeckID: deckTrackLoadStateByDeckID,
            deckTrackAnalysisStateByDeckID: deckTrackAnalysisStateByDeckID
        )
        container.homeViewModel.audioService.setEngineErrorMessage(engineErrorMessage)

        return container
    }
}
#endif
