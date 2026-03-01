import Foundation

@MainActor
final class HomeAudioService {
    private let audioEngine: any TwoDeckAudioEngine
    private let engineStateService: HomeEngineStateService
    private let scratchInteractionService: ScratchInteractionService
    private let deckSyncService: DeckSyncService

    private let audioStateBroadcaster = AsyncStreamBroadcaster<HomeAudioState>()
    private let mixerStateBroadcaster = AsyncStreamBroadcaster<MixerState>()
    private let deckRuntimeBroadcasterByDeckID: [DeckID: AsyncStreamBroadcaster<HomeDeckRuntimeState>]
    private let transportTickBroadcaster = AsyncStreamBroadcaster<AudioEngineTransportTick?>()
    private let engineErrorBroadcaster = AsyncStreamBroadcaster<String?>()
    private var syncedIndicatorStateByDeckID: [DeckID: Bool]
    private var deckRuntimeStateCacheByDeckID: [DeckID: HomeDeckRuntimeState]

    private(set) var audioState: HomeAudioState

    init(
        audioEngine: any TwoDeckAudioEngine,
        initialEngineErrorMessage: String? = nil
    ) {
        self.audioEngine = audioEngine
        self.engineStateService = HomeEngineStateService(audioEngine: audioEngine)
        self.scratchInteractionService = ScratchInteractionService(audioEngine: audioEngine)
        self.deckSyncService = DeckSyncService(audioEngine: audioEngine)
        self.deckRuntimeBroadcasterByDeckID = Dictionary(
            uniqueKeysWithValues: DeckID.allCases.map { ($0, AsyncStreamBroadcaster<HomeDeckRuntimeState>()) }
        )
        self.syncedIndicatorStateByDeckID = Dictionary(
            uniqueKeysWithValues: DeckID.allCases.map { ($0, false) }
        )
        self.deckRuntimeStateCacheByDeckID = [:]
        self.audioState = HomeAudioState(
            snapshot: audioEngine.state,
            engineErrorMessage: initialEngineErrorMessage
        )
        rebuildDeckRuntimeStateCache(for: audioEngine.state)

        configureServices()
        engineStateService.start()
    }

    isolated deinit {
        engineStateService.stop()
    }

    var snapshot: AudioEngineSnapshot {
        audioState.snapshot
    }

    var mixerState: MixerState {
        audioState.mixerState
    }

    var engineErrorMessage: String? {
        audioState.engineErrorMessage
    }

    func audioStateStream() -> AsyncStream<HomeAudioState> {
        audioStateBroadcaster.makeStream(initialValue: audioState)
    }

    func mixerStateStream() -> AsyncStream<MixerState> {
        mixerStateBroadcaster.makeStream(initialValue: mixerState)
    }

    func deckRuntimeState(for deckID: DeckID) -> HomeDeckRuntimeState {
        if let runtimeState = deckRuntimeStateCacheByDeckID[deckID] {
            return runtimeState
        }

        let runtimeState = makeDeckRuntimeState(for: deckID, snapshot: snapshot)
        deckRuntimeStateCacheByDeckID[deckID] = runtimeState
        return runtimeState
    }

    func deckRuntimeStateStream(for deckID: DeckID) -> AsyncStream<HomeDeckRuntimeState> {
        guard let broadcaster = deckRuntimeBroadcasterByDeckID[deckID] else {
            return AsyncStream { continuation in
                continuation.finish()
            }
        }
        return broadcaster.makeStream(initialValue: deckRuntimeState(for: deckID))
    }

    func transportTickStream() -> AsyncStream<AudioEngineTransportTick?> {
        transportTickBroadcaster.makeStream(initialValue: nil)
    }

    func engineErrorMessageStream() -> AsyncStream<String?> {
        engineErrorBroadcaster.makeStream(initialValue: audioState.engineErrorMessage)
    }

    func configureTrackAnalysisStateProvider(
        _ provider: @escaping @MainActor (DeckID) -> DeckTrackAnalysisState
    ) {
        deckSyncService.configureStateProviders(
            snapshotProvider: { [weak self] in
                self?.snapshot ?? .empty
            },
            trackAnalysisStateProvider: provider
        )
    }

    func setEngineErrorMessage(_ message: String?) {
        guard audioState.engineErrorMessage != message else {
            return
        }

        audioState.engineErrorMessage = message
        let currentAudioState = audioState
        audioStateBroadcaster.yield(currentAudioState)
        engineErrorBroadcaster.yield(message)
    }

    func resetEngine(to initialSnapshot: LessonStateSnapshot) {
        setEngineErrorMessage(nil)
        transportTickBroadcaster.yield(nil)

        Task { [weak self] in
            guard let self else { return }

            for deckID in DeckID.allCases {
                await self.audioEngine.pause(deck: deckID)
                await self.audioEngine.unload(deck: deckID)
                await self.audioEngine.setChannelLevel(1, on: deckID)

                for band in MixerEQBand.allCases {
                    await self.audioEngine.setEQ(0.5, band: band, on: deckID)
                }
            }

            await self.audioEngine.setCrossfader(initialSnapshot.mixerState.crossfader)
        }
    }

    func togglePlayback(on deckID: DeckID) {
        Task { [weak self] in
            guard let self else { return }

            guard let deckState = self.snapshot.deckState(for: deckID) else {
                return
            }

            do {
                if deckState.transport.playbackStatus == .playing {
                    await self.audioEngine.pause(deck: deckID)
                } else {
                    try await self.audioEngine.play(deck: deckID)
                }

                self.setEngineErrorMessage(nil)
            } catch {
                self.record(error)
            }
        }
    }

    func cueDeck(_ deckID: DeckID) {
        Task { [weak self] in
            guard let self else { return }
            await self.audioEngine.cue(deck: deckID)
        }
    }

    func seek(_ deckID: DeckID, to time: TimeInterval) async {
        do {
            _ = try await audioEngine.seek(deck: deckID, to: time)
            setEngineErrorMessage(nil)
        } catch {
            record(error)
        }
    }

    func beginDeckScratch(_ deckID: DeckID) {
        scratchInteractionService.beginDeckScratch(deckID)
    }

    func updateDeckScratch(_ deckID: DeckID, targetOffsetSeconds: Double) {
        scratchInteractionService.updateDeckScratch(deckID, targetOffsetSeconds: targetOffsetSeconds)
    }

    func endDeckScratch(_ deckID: DeckID) {
        scratchInteractionService.endDeckScratch(deckID)
    }

    func beginWaveformScratch(_ deckID: DeckID) {
        scratchInteractionService.beginWaveformScratch(deckID)
    }

    func updateWaveformScratch(
        _ deckID: DeckID,
        target: ScratchTargetContractValue
    ) {
        scratchInteractionService.updateWaveformScratch(deckID, target: target)
    }

    func endWaveformScratch(_ deckID: DeckID) {
        scratchInteractionService.endWaveformScratch(deckID)
    }

    func setCrossfader(_ value: Double) {
        Task { [weak self] in
            guard let self else { return }
            await self.audioEngine.setCrossfader(value)
        }
    }

    func setTempoAdjustment(_ value: Double, on deckID: DeckID) {
        Task { [weak self] in
            guard let self else { return }
            await self.audioEngine.setTempoAdjustment(value, on: deckID)
        }
    }

    func syncDeck(_ deckID: DeckID) {
        deckSyncService.syncDeck(deckID)
    }

    func setEQ(_ value: Double, band: MixerEQBand, on deckID: DeckID) {
        Task { [weak self] in
            guard let self else { return }
            await self.audioEngine.setEQ(value, band: band, on: deckID)
        }
    }

    func setLevel(_ value: Double, on deckID: DeckID) {
        Task { [weak self] in
            guard let self else { return }
            await self.audioEngine.setChannelLevel(value, on: deckID)
        }
    }

    private func configureServices() {
        scratchInteractionService.configureDeckStateProvider { [weak self] deckID in
            self?.snapshot.deckState(for: deckID)
        }
        scratchInteractionService.configureOnCommandApplied { [weak self] in
            self?.setEngineErrorMessage(nil)
        }

        deckSyncService.configureEngineErrorHandler { [weak self] message in
            self?.setEngineErrorMessage(message)
        }

        engineStateService.setStateUpdateHandler { [weak self] engineState in
            self?.handleEngineStateUpdate(engineState)
        }
        engineStateService.setTransportTickHandler { [weak self] tick in
            self?.transportTickBroadcaster.yield(tick)
        }
    }

    private func handleEngineStateUpdate(_ engineState: AudioEngineSnapshot) {
        guard audioState.snapshot != engineState else {
            return
        }

        audioState.snapshot = engineState
        let currentAudioState = audioState
        audioStateBroadcaster.yield(currentAudioState)
        mixerStateBroadcaster.yield(engineState.mixerState)
        rebuildDeckRuntimeStateCache(for: engineState)

        for deckID in DeckID.allCases {
            guard let runtimeState = deckRuntimeStateCacheByDeckID[deckID] else {
                continue
            }
            deckRuntimeBroadcasterByDeckID[deckID]?.yield(runtimeState)
        }
    }

    private func rebuildDeckRuntimeStateCache(for snapshot: AudioEngineSnapshot) {
        for deckID in DeckID.allCases {
            deckRuntimeStateCacheByDeckID[deckID] = makeDeckRuntimeState(
                for: deckID,
                snapshot: snapshot
            )
        }
    }

    private func makeDeckRuntimeState(
        for deckID: DeckID,
        snapshot: AudioEngineSnapshot
    ) -> HomeDeckRuntimeState {
        let wasSynced = syncedIndicatorStateByDeckID[deckID] ?? false
        let isSynced = deckSyncService.isSynced(
            for: deckID,
            snapshot: snapshot,
            wasSynced: wasSynced
        )
        syncedIndicatorStateByDeckID[deckID] = isSynced

        return HomeDeckRuntimeState(
            deckID: deckID,
            deckState: snapshot.deckState(for: deckID) ?? DeckState(deckID: deckID),
            channelState: snapshot.mixerState.channelState(for: deckID),
            crossfader: snapshot.mixerState.crossfader,
            isSyncEnabled: deckSyncService.isSyncEnabled(for: deckID, snapshot: snapshot),
            isSynced: isSynced
        )
    }

    private func record(_ error: Error) {
        setEngineErrorMessage(localizedMessage(for: error))
    }

    private func localizedMessage(for error: Error) -> String {
        if let localizedError = error as? LocalizedError,
           let message = localizedError.errorDescription {
            return message
        }

        return error.localizedDescription
    }
}
