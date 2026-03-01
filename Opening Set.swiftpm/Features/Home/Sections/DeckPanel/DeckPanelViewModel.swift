import Foundation
import Observation

@MainActor
@Observable
final class DeckPanelViewModel {
    let deckID: DeckID
    let transportViewModel: DeckTransportViewModel
    let waveformViewModel: WaveformDeckViewModel

    private(set) var loadedTrack: Track?
    private(set) var resolvedBPM: Double?
    private(set) var channelState: MixerChannelState
    private(set) var isProminent: Bool
    private(set) var trackLoadState: DeckTrackLoadState
    private(set) var trackAnalysisState: DeckTrackAnalysisState
    private(set) var isSyncEnabled: Bool
    private(set) var isSynced: Bool

    private var currentDeckState: DeckState
    private var currentCrossfader: Double
    private var waveformWindowState: DeckWaveformWindowState?

    private let audioService: HomeAudioService?
    private let trackPipelineService: HomeTrackPipelineService?

    private var deckRuntimeTask: Task<Void, Never>?
    private var deckPipelineTask: Task<Void, Never>?

    var originalBPM: Double? {
        resolvedBPM
    }

    var effectiveBPM: Double? {
        guard
            let originalBPM,
            originalBPM.isFinite,
            originalBPM > 0
        else {
            return nil
        }

        let rate = DeckTransportState.playbackRate(forTempoAdjustment: transportViewModel.tempoAdjustment)
        let effective = originalBPM * rate
        guard effective.isFinite, effective > 0 else {
            return nil
        }

        return effective
    }

    var bpmDelta: Double? {
        guard
            let effectiveBPM,
            let originalBPM
        else {
            return nil
        }

        return effectiveBPM - originalBPM
    }

    var tempoDeltaPercent: Double? {
        guard
            let bpmDelta,
            let originalBPM,
            originalBPM.isFinite,
            originalBPM > 0
        else {
            return nil
        }

        let deltaPercent = (bpmDelta / originalBPM) * 100
        guard deltaPercent.isFinite else {
            return nil
        }

        return deltaPercent
    }

    var waveformTimingState: DeckWaveformTimingState? {
        guard case .ready(let analysis, _) = trackAnalysisState else {
            return nil
        }

        return DeckWaveformTimingState(analysis: analysis)
    }

    init(
        deckRuntimeState: HomeDeckRuntimeState,
        trackPipelineState: HomeDeckTrackPipelineState,
        waveformDataAnalyzer: any WaveformDataAnalyzing,
        onSeekToTime: @escaping @MainActor (TimeInterval) async -> Void,
        audioService: HomeAudioService? = nil,
        trackPipelineService: HomeTrackPipelineService? = nil
    ) {
        self.deckID = deckRuntimeState.deckID
        self.currentDeckState = deckRuntimeState.deckState
        self.currentCrossfader = deckRuntimeState.crossfader
        self.loadedTrack = deckRuntimeState.deckState.loadedTrack
        self.resolvedBPM = deckRuntimeState.deckState.resolvedBPM
        self.channelState = deckRuntimeState.channelState
        self.isProminent = Self.resolveProminence(
            deckID: deckRuntimeState.deckID,
            loadedTrack: deckRuntimeState.deckState.loadedTrack,
            channelState: deckRuntimeState.channelState,
            crossfader: deckRuntimeState.crossfader
        )
        self.trackLoadState = trackPipelineState.trackLoadState
        self.trackAnalysisState = trackPipelineState.trackAnalysisState
        self.isSyncEnabled = deckRuntimeState.isSyncEnabled
        self.isSynced = deckRuntimeState.isSynced
        self.audioService = audioService
        self.trackPipelineService = trackPipelineService
        self.transportViewModel = DeckTransportViewModel(transport: deckRuntimeState.deckState.transport)
        self.waveformViewModel = WaveformDeckViewModel(
            deckID: deckRuntimeState.deckID,
            waveformDataAnalyzer: waveformDataAnalyzer,
            seekAction: onSeekToTime
        )
        self.waveformWindowState = nil

        waveformViewModel.configureWaveformScratchActions(
            onBegin: { [weak self] in
                self?.beginWaveformScratch()
            },
            onUpdate: { [weak self] target in
                self?.updateWaveformScratch(target)
            },
            onEnd: { [weak self] in
                self?.endWaveformScratch()
            }
        )

        refreshWaveformProjection()
    }

    convenience init(
        deckID: DeckID,
        audioService: HomeAudioService,
        trackPipelineService: HomeTrackPipelineService,
        waveformDataAnalyzer: any WaveformDataAnalyzing,
        onSeekToTime: @escaping @MainActor (TimeInterval) async -> Void
    ) {
        self.init(
            deckRuntimeState: audioService.deckRuntimeState(for: deckID),
            trackPipelineState: trackPipelineService.deckPipelineState(for: deckID),
            waveformDataAnalyzer: waveformDataAnalyzer,
            onSeekToTime: onSeekToTime,
            audioService: audioService,
            trackPipelineService: trackPipelineService
        )

        bind(deckRuntimeStateStream: audioService.deckRuntimeStateStream(for: deckID))
        bind(deckPipelineStateStream: trackPipelineService.deckPipelineStateStream(for: deckID))
    }

    func update(deckRuntimeState: HomeDeckRuntimeState) {
        currentDeckState = deckRuntimeState.deckState
        currentCrossfader = deckRuntimeState.crossfader

        transportViewModel.update(transport: deckRuntimeState.deckState.transport)

        if loadedTrack != deckRuntimeState.deckState.loadedTrack {
            loadedTrack = deckRuntimeState.deckState.loadedTrack
        }

        if resolvedBPM != deckRuntimeState.deckState.resolvedBPM {
            resolvedBPM = deckRuntimeState.deckState.resolvedBPM
        }

        if channelState != deckRuntimeState.channelState {
            channelState = deckRuntimeState.channelState
        }

        if isSyncEnabled != deckRuntimeState.isSyncEnabled {
            isSyncEnabled = deckRuntimeState.isSyncEnabled
        }

        if isSynced != deckRuntimeState.isSynced {
            isSynced = deckRuntimeState.isSynced
        }

        let nextProminence = Self.resolveProminence(
            deckID: deckID,
            loadedTrack: deckRuntimeState.deckState.loadedTrack,
            channelState: deckRuntimeState.channelState,
            crossfader: deckRuntimeState.crossfader
        )
        if isProminent != nextProminence {
            isProminent = nextProminence
        }

        refreshWaveformProjection()
    }

    func update(trackPipelineState: HomeDeckTrackPipelineState) {
        if trackLoadState != trackPipelineState.trackLoadState {
            trackLoadState = trackPipelineState.trackLoadState
        }

        if trackAnalysisState != trackPipelineState.trackAnalysisState {
            trackAnalysisState = trackPipelineState.trackAnalysisState
        }

        refreshWaveformProjection()
    }

    func loadBundledTrack(_ source: BundledTrackSource) {
        trackPipelineService?.loadBundledTrack(source, on: deckID)
    }

    func loadLocalTrack() {
        trackPipelineService?.requestLocalTrackImport(for: deckID)
    }

    func togglePlayback() {
        audioService?.togglePlayback(on: deckID)
    }

    func cue() {
        audioService?.cueDeck(deckID)
    }

    func sync() {
        audioService?.syncDeck(deckID)
    }

    func setTempoAdjustment(_ value: Double) {
        audioService?.setTempoAdjustment(value, on: deckID)
    }

    func beginJogScratch() {
        audioService?.beginDeckScratch(deckID)
    }

    func updateJogScratch(_ targetOffsetSeconds: Double) {
        audioService?.updateDeckScratch(deckID, targetOffsetSeconds: targetOffsetSeconds)
    }

    func endJogScratch() {
        audioService?.endDeckScratch(deckID)
    }

    func beginWaveformScratch() {
        audioService?.beginWaveformScratch(deckID)
    }

    func updateWaveformScratch(_ target: ScratchTargetContractValue) {
        audioService?.updateWaveformScratch(deckID, target: target)
    }

    func endWaveformScratch() {
        audioService?.endWaveformScratch(deckID)
    }

    func bind(deckRuntimeStateStream: AsyncStream<HomeDeckRuntimeState>) {
        deckRuntimeTask?.cancel()
        deckRuntimeTask = Task { @MainActor [weak self] in
            for await deckRuntimeState in deckRuntimeStateStream {
                self?.update(deckRuntimeState: deckRuntimeState)
            }
        }
    }

    func bind(deckPipelineStateStream: AsyncStream<HomeDeckTrackPipelineState>) {
        deckPipelineTask?.cancel()
        deckPipelineTask = Task { @MainActor [weak self] in
            for await deckPipelineState in deckPipelineStateStream {
                self?.update(trackPipelineState: deckPipelineState)
            }
        }
    }

    isolated deinit {
        deckRuntimeTask?.cancel()
        deckPipelineTask?.cancel()
    }

    private func refreshWaveformProjection() {
        waveformWindowState = Self.projectWaveformWindowState(
            deckID: deckID,
            deckState: currentDeckState,
            trackAnalysisState: trackAnalysisState,
            previous: waveformWindowState
        )

        waveformViewModel.update(
            deckState: currentDeckState,
            trackLoadState: trackLoadState,
            trackAnalysisState: trackAnalysisState,
            waveformWindowState: waveformWindowState
        )
    }

    private static func resolveProminence(
        deckID: DeckID,
        loadedTrack: Track?,
        channelState: MixerChannelState,
        crossfader: Double
    ) -> Bool {
        DJTheme.isDeckAudible(
            deckID: deckID,
            hasLoadedTrack: loadedTrack != nil,
            channelLevel: channelState.level,
            crossfader: crossfader
        )
    }

    static func projectWaveformWindowState(
        deckID: DeckID,
        deckState: DeckState,
        trackAnalysisState _: DeckTrackAnalysisState,
        previous: DeckWaveformWindowState?
    ) -> DeckWaveformWindowState {
        let trackDuration = max(0.001, deckState.loadedTrack?.duration ?? previous?.overview.duration ?? 1)
        let focusTime = min(max(0, deckState.transport.currentTime), trackDuration)
        let overviewBeatsVisible = previous?.overview.beatsVisible
            ?? WaveformDefaults.defaultOverviewBeatsVisible
        let zoomBeatsVisible = previous?.playingZoom.beatsVisible
            ?? WaveformDefaults.defaultPlayingZoomBeatsVisible
        let zoomDuration = resolvedZoomDuration(for: deckState)

        return DeckWaveformWindowState(
            deckID: deckID,
            overview: WaveformWindow(
                kind: .fullTrackOverview,
                startTime: 0,
                duration: trackDuration,
                focusTime: focusTime,
                beatsVisible: overviewBeatsVisible
            ),
            playingZoom: WaveformWindow(
                kind: .playingZoom,
                startTime: max(0, focusTime - (zoomDuration * 0.5)),
                duration: zoomDuration,
                focusTime: focusTime,
                beatsVisible: zoomBeatsVisible
            )
        )
    }

    static func resolvedZoomDuration(
        for deckState: DeckState
    ) -> TimeInterval {
        WaveformDefaults.resolvedPlayingZoomDuration(
            forSteadyPlaybackRate: deckState.transport.steadyPlaybackRate
        )
    }
}
