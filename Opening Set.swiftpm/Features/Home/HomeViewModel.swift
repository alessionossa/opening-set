import Foundation
import Observation

@MainActor
@Observable
final class HomeViewModel {
    private let initialSnapshot: LessonStateSnapshot
    private var localTrackImportRequestTask: Task<Void, Never>?
    private var lessonSyncTask: Task<Void, Never>?

    private(set) var requestedLocalImportDeckID: DeckID?

    let audioService: HomeAudioService
    let trackPipelineService: HomeTrackPipelineService
    let lessonService: HomeLessonService
    let bundledTrackSources: [BundledTrackSource]

    init(
        snapshot: LessonStateSnapshot,
        contracts: [LessonStepContract],
        audioEngine: any TwoDeckAudioEngine,
        bundledTrackCatalog: any BundledTrackCatalogProviding,
        trackLoader: any TrackLoading,
        trackTimingAnalyzer: any TrackTimingAnalyzing,
        waveformDataAnalyzer: (any WaveformDataAnalyzing)? = nil,
        gateEvaluator: any LessonGateEvaluating = DeterministicLessonGateEvaluator(),
        progressReducer: any LessonProgressReducing = DeterministicLessonProgressReducer()
    ) {
        let mergedSnapshot = LessonStateSnapshot(
            deckStates: audioEngine.state.deckStates,
            mixerState: audioEngine.state.mixerState,
            progress: snapshot.progress,
            waveformWindows: []
        )

        let audioService = HomeAudioService(audioEngine: audioEngine)
        let trackPipelineService = HomeTrackPipelineService(
            trackLoader: trackLoader,
            trackTimingAnalyzer: trackTimingAnalyzer,
            audioEngine: audioEngine
        )
        let lessonService = HomeLessonService(
            snapshot: mergedSnapshot,
            contracts: contracts,
            gateEvaluator: gateEvaluator,
            progressReducer: progressReducer
        )

        self.initialSnapshot = mergedSnapshot
        self.audioService = audioService
        self.trackPipelineService = trackPipelineService
        self.lessonService = lessonService
        self.bundledTrackSources = bundledTrackCatalog.bundledSources

        audioService.configureTrackAnalysisStateProvider { [weak trackPipelineService] deckID in
            trackPipelineService?.trackAnalysisState(for: deckID) ?? .idle
        }

        let audioStateStream = audioService.audioStateStream()
        lessonSyncTask = Task { @MainActor [weak self] in
            for await audioState in audioStateStream {
                self?.lessonService.applyAudioSnapshot(audioState.snapshot)
            }
        }

        let localTrackImportRequestStream = trackPipelineService.localTrackImportRequestStream()
        localTrackImportRequestTask = Task { @MainActor [weak self] in
            for await deckID in localTrackImportRequestStream {
                self?.requestedLocalImportDeckID = deckID
            }
        }
    }

    isolated deinit {
        localTrackImportRequestTask?.cancel()
        lessonSyncTask?.cancel()
    }

    var snapshot: LessonStateSnapshot {
        let audioSnapshot = audioService.snapshot
        let waveformWindows = DeckID.allCases.map { deckID in
            DeckPanelViewModel.projectWaveformWindowState(
                deckID: deckID,
                deckState: audioSnapshot.deckState(for: deckID) ?? DeckState(deckID: deckID),
                trackAnalysisState: trackPipelineService.trackAnalysisState(for: deckID),
                previous: nil
            )
        }

        return LessonStateSnapshot(
            deckStates: audioSnapshot.deckStates,
            mixerState: audioSnapshot.mixerState,
            progress: lessonService.lessonState.progress,
            waveformWindows: waveformWindows
        )
    }

    var evaluation: LessonStepEvaluation {
        lessonService.evaluation
    }

    var engineErrorMessage: String? {
        audioService.engineErrorMessage
    }

    var deckTrackLoadStateByDeckID: [DeckID: DeckTrackLoadState] {
        trackPipelineService.deckTrackLoadStateByDeckID
    }

    var deckTrackAnalysisStateByDeckID: [DeckID: DeckTrackAnalysisState] {
        trackPipelineService.deckTrackAnalysisStateByDeckID
    }

    var missingRequirements: [LessonRequirement] {
        lessonService.missingRequirements
    }

    var canAdvance: Bool {
        lessonService.canAdvance
    }

    func trackLoadState(for deckID: DeckID) -> DeckTrackLoadState {
        trackPipelineService.trackLoadState(for: deckID)
    }

    func trackAnalysisState(for deckID: DeckID) -> DeckTrackAnalysisState {
        trackPipelineService.trackAnalysisState(for: deckID)
    }

    func advanceIfPossible() {
        lessonService.advanceIfPossible()
    }

    func restartLessonJourney() {
        resetToInitialState()
    }

    func resetFixture() {
        resetToInitialState()
    }

    private func resetToInitialState() {
        requestedLocalImportDeckID = nil
        trackPipelineService.reset()
        lessonService.resetToInitialProgress()
        audioService.resetEngine(to: initialSnapshot)
    }

    func loadBundledTrack(_ source: BundledTrackSource, on deckID: DeckID) {
        trackPipelineService.loadBundledTrack(source, on: deckID)
    }

    func loadLocalTrack(from fileURL: URL, on deckID: DeckID) {
        trackPipelineService.loadLocalTrack(from: fileURL, on: deckID)
    }

    func recordLocalFileImportFailure(_ error: Error, on deckID: DeckID) {
        trackPipelineService.recordLocalFileImportFailure(error, on: deckID)
    }

    func clearRequestedLocalImportDeckID() {
        requestedLocalImportDeckID = nil
    }
}

#if DEBUG
extension HomeViewModel {
    static func fixture(
        _ scenario: LessonFixtureScenario,
        deckTrackLoadStateByDeckID: [DeckID: DeckTrackLoadState] = [:],
        deckTrackAnalysisStateByDeckID: [DeckID: DeckTrackAnalysisState] = [:],
        engineErrorMessage: String? = nil
    ) -> HomeViewModel {
        let snapshot = LessonFixtures.snapshot(for: scenario)
        let viewModel = HomeViewModel(
            snapshot: snapshot,
            contracts: LessonFixtures.stepContracts,
            audioEngine: MockTwoDeckAudioEngine(seedSnapshot: AudioEngineSnapshot(lessonSnapshot: snapshot)),
            bundledTrackCatalog: DefaultBundledTrackCatalog(),
            trackLoader: FixtureTrackLoader(),
            trackTimingAnalyzer: FixtureTrackTimingAnalysisService()
        )

        viewModel.trackPipelineService.debugApplyFixtureOverrides(
            deckTrackLoadStateByDeckID: deckTrackLoadStateByDeckID,
            deckTrackAnalysisStateByDeckID: deckTrackAnalysisStateByDeckID
        )
        viewModel.audioService.setEngineErrorMessage(engineErrorMessage)

        return viewModel
    }
}
#endif
