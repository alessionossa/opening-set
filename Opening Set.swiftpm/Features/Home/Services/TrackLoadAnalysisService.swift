import Foundation

@MainActor
final class HomeTrackPipelineService {
    private let trackLoader: any TrackLoading
    private let trackTimingAnalyzer: any TrackTimingAnalyzing
    private let audioEngine: any TwoDeckAudioEngine

    private var pipelineBroadcasterByDeckID: [DeckID: AsyncStreamBroadcaster<HomeDeckTrackPipelineState>]
    private let localTrackImportRequestBroadcaster = AsyncStreamBroadcaster<DeckID>()
    private let errorMessageBroadcaster = AsyncStreamBroadcaster<String?>()

    private(set) var deckTrackLoadStateByDeckID: [DeckID: DeckTrackLoadState]
    private(set) var deckTrackAnalysisStateByDeckID: [DeckID: DeckTrackAnalysisState]
    private(set) var engineErrorMessage: String?

    init(
        trackLoader: any TrackLoading,
        trackTimingAnalyzer: any TrackTimingAnalyzing,
        audioEngine: any TwoDeckAudioEngine
    ) {
        self.trackLoader = trackLoader
        self.trackTimingAnalyzer = trackTimingAnalyzer
        self.audioEngine = audioEngine
        self.pipelineBroadcasterByDeckID = Dictionary(
            uniqueKeysWithValues: DeckID.allCases.map { ($0, AsyncStreamBroadcaster<HomeDeckTrackPipelineState>()) }
        )
        self.deckTrackLoadStateByDeckID = Dictionary(
            uniqueKeysWithValues: DeckID.allCases.map { ($0, .idle) }
        )
        self.deckTrackAnalysisStateByDeckID = Dictionary(
            uniqueKeysWithValues: DeckID.allCases.map { ($0, .idle) }
        )
        self.engineErrorMessage = nil
    }

    func reset() {
        deckTrackLoadStateByDeckID = Dictionary(
            uniqueKeysWithValues: DeckID.allCases.map { ($0, .idle) }
        )
        deckTrackAnalysisStateByDeckID = Dictionary(
            uniqueKeysWithValues: DeckID.allCases.map { ($0, .idle) }
        )
        setEngineErrorMessage(nil)

        for deckID in DeckID.allCases {
            publishPipelineState(for: deckID)
        }
    }

    func trackLoadState(for deckID: DeckID) -> DeckTrackLoadState {
        deckTrackLoadStateByDeckID[deckID] ?? .idle
    }

    func trackAnalysisState(for deckID: DeckID) -> DeckTrackAnalysisState {
        deckTrackAnalysisStateByDeckID[deckID] ?? .idle
    }

    func deckPipelineState(for deckID: DeckID) -> HomeDeckTrackPipelineState {
        HomeDeckTrackPipelineState(
            deckID: deckID,
            trackLoadState: trackLoadState(for: deckID),
            trackAnalysisState: trackAnalysisState(for: deckID)
        )
    }

    func deckPipelineStateStream(for deckID: DeckID) -> AsyncStream<HomeDeckTrackPipelineState> {
        guard let broadcaster = pipelineBroadcasterByDeckID[deckID] else {
            return AsyncStream { continuation in
                continuation.finish()
            }
        }

        return broadcaster.makeStream(initialValue: deckPipelineState(for: deckID))
    }

    func requestLocalTrackImport(for deckID: DeckID) {
        localTrackImportRequestBroadcaster.yield(deckID)
    }

    func localTrackImportRequestStream() -> AsyncStream<DeckID> {
        localTrackImportRequestBroadcaster.makeStream()
    }

    func engineErrorMessageStream() -> AsyncStream<String?> {
        errorMessageBroadcaster.makeStream(initialValue: engineErrorMessage)
    }

    func loadBundledTrack(_ source: BundledTrackSource, on deckID: DeckID) {
        runTrackLoad(on: deckID, sourceKind: .bundledSample) { [trackLoader] in
            try await trackLoader.loadBundledTrack(from: source)
        }
    }

    func loadLocalTrack(from fileURL: URL, on deckID: DeckID) {
        runTrackLoad(on: deckID, sourceKind: .localLibrary) { [trackLoader] in
            let hasAccess = fileURL.startAccessingSecurityScopedResource()
            defer {
                if hasAccess {
                    fileURL.stopAccessingSecurityScopedResource()
                }
            }

            return try await trackLoader.loadLocalTrack(from: fileURL)
        }
    }

    func recordLocalFileImportFailure(_ error: Error, on deckID: DeckID) {
        if let cocoaError = error as? CocoaError,
           cocoaError.code == .userCancelled {
            deckTrackLoadStateByDeckID[deckID] = .idle
            publishPipelineState(for: deckID)
            return
        }

        recordTrackLoading(error: error, on: deckID)
    }

    private func runTrackLoad(
        on deckID: DeckID,
        sourceKind: TrackSourceKind,
        operation: @escaping @Sendable () async throws -> Track
    ) {
        deckTrackLoadStateByDeckID[deckID] = .loading(sourceKind: sourceKind)
        publishPipelineState(for: deckID)

        Task { [weak self] in
            guard let self else { return }

            do {
                let track = try await operation()
                try await self.audioEngine.load(track: track, on: deckID)

                self.deckTrackLoadStateByDeckID[deckID] = .idle
                self.deckTrackAnalysisStateByDeckID[deckID] = .analyzing
                self.publishPipelineState(for: deckID)
                self.setEngineErrorMessage(nil)
                self.runTrackTimingAnalysis(track, on: deckID)
            } catch {
                self.recordTrackLoading(error: error, on: deckID)
            }
        }
    }

    private func runTrackTimingAnalysis(_ track: Track, on deckID: DeckID) {
        Task(priority: .utility) { [weak self] in
            guard let self else { return }

            do {
                let outcome = try await self.trackTimingAnalyzer.analyze(track: track)
                guard self.isTrackLoaded(track.id, on: deckID) else { return }

                await self.audioEngine.setOperationalBPM(
                    outcome.analysis.bpm,
                    on: deckID,
                    expectedTrackID: track.id
                )
                guard self.isTrackLoaded(track.id, on: deckID) else { return }

                self.deckTrackAnalysisStateByDeckID[deckID] = .ready(
                    analysis: outcome.analysis,
                    source: outcome.source
                )
                self.publishPipelineState(for: deckID)
                self.setEngineErrorMessage(nil)
            } catch {
                guard self.isTrackLoaded(track.id, on: deckID) else { return }

                let message = self.localizedMessage(for: error)
                self.deckTrackAnalysisStateByDeckID[deckID] = .failed(message: message)
                self.publishPipelineState(for: deckID)
                self.setEngineErrorMessage(message)
            }
        }
    }

    private func recordTrackLoading(error: Error, on deckID: DeckID) {
        let message = localizedMessage(for: error)
        deckTrackLoadStateByDeckID[deckID] = .failed(message: message)
        publishPipelineState(for: deckID)
        setEngineErrorMessage(message)
    }

    private func publishPipelineState(for deckID: DeckID) {
        pipelineBroadcasterByDeckID[deckID]?.yield(deckPipelineState(for: deckID))
    }

    private func isTrackLoaded(_ trackID: Track.ID, on deckID: DeckID) -> Bool {
        audioEngine.liveState().deckState(for: deckID)?.loadedTrack?.id == trackID
    }

    private func setEngineErrorMessage(_ message: String?) {
        guard engineErrorMessage != message else {
            return
        }

        engineErrorMessage = message
        errorMessageBroadcaster.yield(message)
    }

    private func localizedMessage(for error: Error) -> String {
        if let localizedError = error as? LocalizedError,
           let message = localizedError.errorDescription {
            return message
        }

        return error.localizedDescription
    }
}

typealias TrackLoadAnalysisService = HomeTrackPipelineService

#if DEBUG
extension HomeTrackPipelineService {
    func debugApplyFixtureOverrides(
        deckTrackLoadStateByDeckID: [DeckID: DeckTrackLoadState],
        deckTrackAnalysisStateByDeckID: [DeckID: DeckTrackAnalysisState]
    ) {
        for (deckID, state) in deckTrackLoadStateByDeckID {
            self.deckTrackLoadStateByDeckID[deckID] = state
            publishPipelineState(for: deckID)
        }

        for (deckID, state) in deckTrackAnalysisStateByDeckID {
            self.deckTrackAnalysisStateByDeckID[deckID] = state
            publishPipelineState(for: deckID)
        }
    }
}
#endif
