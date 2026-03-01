import Foundation

@MainActor
final class DeckSyncService {
    private let audioEngine: any TwoDeckAudioEngine

    private var snapshotProvider: (@MainActor () -> AudioEngineSnapshot)?
    private var trackAnalysisStateProvider: (@MainActor (DeckID) -> DeckTrackAnalysisState)?
    private var onEngineErrorMessage: (@MainActor (String?) -> Void)?

    private static let residualCorrectionTimeTolerance: TimeInterval = 0.01
    private static let minimumResidualCorrectionThresholdInBeats: Double = 0.015
    private static let maximumResidualCorrectionThresholdInBeats: Double = 0.03
    private static let minimumResidualCorrectionJumpSecondsFloor: TimeInterval = 0.004
    private static let minimumResidualCorrectionJumpInBeats: Double = 1.0 / 256.0
    private static let maximumResidualCorrectionJumpInBeats: Double = 0.2
    private static let syncedTempoDeltaEnterToleranceBPM: Double = 0.5
    private static let syncedTempoDeltaExitToleranceBPM: Double = 0.8
    private static let syncedPhaseDistanceEnterTolerance: Double = 0.02
    private static let syncedPhaseDistanceExitTolerance: Double = 0.04

    init(audioEngine: any TwoDeckAudioEngine) {
        self.audioEngine = audioEngine
    }

    func configureStateProviders(
        snapshotProvider: @escaping @MainActor () -> AudioEngineSnapshot,
        trackAnalysisStateProvider: @escaping @MainActor (DeckID) -> DeckTrackAnalysisState
    ) {
        self.snapshotProvider = snapshotProvider
        self.trackAnalysisStateProvider = trackAnalysisStateProvider
    }

    func configureEngineErrorHandler(
        _ onEngineErrorMessage: @escaping @MainActor (String?) -> Void
    ) {
        self.onEngineErrorMessage = onEngineErrorMessage
    }

    func syncDeck(_ deckID: DeckID) {
        Task { [weak self] in
            guard let self else { return }
            guard let snapshot = self.snapshotProvider?() else { return }
            guard self.isSyncEnabled(for: deckID, snapshot: snapshot) else {
                return
            }

            let targetDeckID = deckID.opposite
            let liveSnapshot = self.audioEngine.liveState()
            guard
                let sourceDeckState = liveSnapshot.deckState(for: deckID),
                let targetDeckState = liveSnapshot.deckState(for: targetDeckID),
                let expectedSourceTrackID = sourceDeckState.loadedTrack?.id,
                let expectedTargetTrackID = targetDeckState.loadedTrack?.id
            else {
                return
            }

            let sourceAnalysis = self.resolvedAnalysis(
                from: self.trackAnalysisStateProvider?(deckID) ?? .idle,
                expectedTrackID: sourceDeckState.loadedTrack?.id
            )
            let targetAnalysis = self.resolvedAnalysis(
                from: self.trackAnalysisStateProvider?(targetDeckID) ?? .idle,
                expectedTrackID: targetDeckState.loadedTrack?.id
            )

            guard let tempoPlan = DeckSyncPlanner.makePlan(
                for: DeckSyncPlanner.Input(
                    sourceDeckState: sourceDeckState,
                    targetDeckState: targetDeckState,
                    sourceAnalysis: nil,
                    targetAnalysis: nil,
                    allowsPhaseAlignment: false
                )
            ) else {
                return
            }

            await self.audioEngine.setTempoAdjustment(tempoPlan.tempoAdjustment, on: deckID)
            guard self.isTrackLoadedInEngine(expectedSourceTrackID, on: deckID),
                  self.isTrackLoadedInEngine(expectedTargetTrackID, on: targetDeckID) else {
                return
            }

            guard
                let sourceAnalysis,
                let targetAnalysis
            else {
                self.onEngineErrorMessage?(nil)
                return
            }

            let phaseSnapshot = self.audioEngine.liveState()
            guard
                let phaseSourceDeckState = phaseSnapshot.deckState(for: deckID),
                let phaseTargetDeckState = phaseSnapshot.deckState(for: targetDeckID),
                phaseSourceDeckState.loadedTrack?.id == expectedSourceTrackID,
                phaseTargetDeckState.loadedTrack?.id == expectedTargetTrackID,
                phaseSourceDeckState.transport.isScratching != true
            else {
                self.onEngineErrorMessage?(nil)
                return
            }

            if let phaseAlignedSeekTime = DeckSyncPlanner.makePlan(
                for: DeckSyncPlanner.Input(
                    sourceDeckState: phaseSourceDeckState,
                    targetDeckState: phaseTargetDeckState,
                    sourceAnalysis: sourceAnalysis,
                    targetAnalysis: targetAnalysis,
                    allowsPhaseAlignment: true
                )
            )?.phaseAlignedSeekTime {
                do {
                    _ = try await self.audioEngine.seek(deck: deckID, to: phaseAlignedSeekTime)
                    guard self.isTrackLoadedInEngine(expectedSourceTrackID, on: deckID),
                          self.isTrackLoadedInEngine(expectedTargetTrackID, on: targetDeckID) else {
                        return
                    }

                    try await self.applyResidualSyncCorrectionIfNeeded(
                        sourceDeckID: deckID,
                        targetDeckID: targetDeckID,
                        expectedSourceTrackID: expectedSourceTrackID,
                        expectedTargetTrackID: expectedTargetTrackID,
                        sourceAnalysis: sourceAnalysis,
                        targetAnalysis: targetAnalysis
                    )
                } catch {
                    self.onEngineErrorMessage?(self.localizedMessage(for: error))
                    return
                }
            }

            self.onEngineErrorMessage?(nil)
        }
    }

    func isSyncEnabled(for deckID: DeckID, snapshot: AudioEngineSnapshot) -> Bool {
        guard
            let sourceDeckState = snapshot.deckState(for: deckID),
            let targetDeckState = snapshot.deckState(for: deckID.opposite),
            sourceDeckState.loadedTrack != nil,
            targetDeckState.loadedTrack != nil
        else {
            return false
        }

        return DeckSyncPlanner.canSyncTempo(
            sourceDeckState: sourceDeckState,
            targetDeckState: targetDeckState
        )
    }

    func isSynced(for deckID: DeckID, snapshot: AudioEngineSnapshot) -> Bool {
        isSynced(for: deckID, snapshot: snapshot, wasSynced: false)
    }

    func isSynced(
        for deckID: DeckID,
        snapshot: AudioEngineSnapshot,
        wasSynced: Bool
    ) -> Bool {
        guard
            isSyncEnabled(for: deckID, snapshot: snapshot),
            let sourceDeckState = snapshot.deckState(for: deckID),
            let targetDeckState = snapshot.deckState(for: deckID.opposite),
            let sourceEffectiveBPM = sourceDeckState.effectiveBPM,
            let targetEffectiveBPM = targetDeckState.effectiveBPM
        else {
            return false
        }

        let tempoDelta = abs(sourceEffectiveBPM - targetEffectiveBPM)
        let tempoDeltaTolerance = wasSynced
            ? Self.syncedTempoDeltaExitToleranceBPM
            : Self.syncedTempoDeltaEnterToleranceBPM
        guard tempoDelta <= tempoDeltaTolerance else {
            return false
        }

        let sourceAnalysis = resolvedAnalysis(
            for: deckID,
            expectedTrackID: sourceDeckState.loadedTrack?.id
        )
        let targetAnalysis = resolvedAnalysis(
            for: deckID.opposite,
            expectedTrackID: targetDeckState.loadedTrack?.id
        )

        guard
            let sourceAnalysis,
            let targetAnalysis
        else {
            // Analysis is optional for sync confidence in this app: when missing,
            // tempo alignment alone is considered synced.
            return true
        }

        guard let phaseDistance = DeckSyncPlanner.phaseDistance(
            sourceTime: sourceDeckState.transport.currentTime,
            sourceAnalysis: sourceAnalysis,
            targetTime: targetDeckState.transport.currentTime,
            targetAnalysis: targetAnalysis
        ) else {
            return false
        }

        let phaseDistanceTolerance = wasSynced
            ? Self.syncedPhaseDistanceExitTolerance
            : Self.syncedPhaseDistanceEnterTolerance
        return phaseDistance <= phaseDistanceTolerance
    }

    private func applyResidualSyncCorrectionIfNeeded(
        sourceDeckID: DeckID,
        targetDeckID: DeckID,
        expectedSourceTrackID: Track.ID,
        expectedTargetTrackID: Track.ID,
        sourceAnalysis: TrackTimingAnalysis,
        targetAnalysis: TrackTimingAnalysis
    ) async throws {
        let correctionSnapshot = audioEngine.liveState()
        guard
            let sourceDeckState = correctionSnapshot.deckState(for: sourceDeckID),
            let targetDeckState = correctionSnapshot.deckState(for: targetDeckID),
            sourceDeckState.loadedTrack?.id == expectedSourceTrackID,
            targetDeckState.loadedTrack?.id == expectedTargetTrackID,
            sourceDeckState.transport.playbackStatus == .playing,
            targetDeckState.transport.playbackStatus == .playing,
            sourceDeckState.transport.isScratching != true
        else {
            return
        }

        guard
            let secondsPerBeat = sourceAnalysis.secondsPerBeat,
            secondsPerBeat.isFinite,
            secondsPerBeat > 0
        else {
            return
        }
        let residualCorrectionThreshold = Self.residualCorrectionThreshold(
            secondsPerBeat: secondsPerBeat
        )

        guard let phaseDistance = DeckSyncPlanner.phaseDistance(
            sourceTime: sourceDeckState.transport.currentTime,
            sourceAnalysis: sourceAnalysis,
            targetTime: targetDeckState.transport.currentTime,
            targetAnalysis: targetAnalysis
        ), phaseDistance > residualCorrectionThreshold else {
            return
        }

        guard let correctionSeekTime = DeckSyncPlanner.makePlan(
            for: DeckSyncPlanner.Input(
                sourceDeckState: sourceDeckState,
                targetDeckState: targetDeckState,
                sourceAnalysis: sourceAnalysis,
                targetAnalysis: targetAnalysis,
                allowsPhaseAlignment: true
            )
        )?.phaseAlignedSeekTime else {
            return
        }

        let correctionJump = abs(correctionSeekTime - sourceDeckState.transport.currentTime)
        let minimumCorrectionJump = Self.minimumResidualCorrectionJump(
            secondsPerBeat: secondsPerBeat
        )
        let maximumCorrectionJump = Self.maximumResidualCorrectionJump(
            secondsPerBeat: secondsPerBeat
        )
        guard correctionJump >= minimumCorrectionJump,
              correctionJump <= maximumCorrectionJump else {
            return
        }

        _ = try await audioEngine.seek(deck: sourceDeckID, to: correctionSeekTime)
    }

    private func isTrackLoadedInEngine(_ trackID: Track.ID, on deckID: DeckID) -> Bool {
        audioEngine.liveState().deckState(for: deckID)?.loadedTrack?.id == trackID
    }

    private func resolvedAnalysis(
        for deckID: DeckID,
        expectedTrackID: Track.ID?
    ) -> TrackTimingAnalysis? {
        resolvedAnalysis(
            from: trackAnalysisStateProvider?(deckID) ?? .idle,
            expectedTrackID: expectedTrackID
        )
    }

    private func resolvedAnalysis(
        from state: DeckTrackAnalysisState,
        expectedTrackID: Track.ID?
    ) -> TrackTimingAnalysis? {
        guard let expectedTrackID else {
            return nil
        }

        guard let analysis = state.resolvedAnalysis else {
            return nil
        }

        guard analysis.trackID == expectedTrackID else {
            return nil
        }

        return analysis
    }

    private func localizedMessage(for error: Error) -> String {
        if let localizedError = error as? LocalizedError,
           let message = localizedError.errorDescription {
            return message
        }

        return error.localizedDescription
    }

    private static func residualCorrectionThreshold(
        secondsPerBeat: TimeInterval
    ) -> Double {
        let beatDistanceForTimeTolerance = residualCorrectionTimeTolerance / secondsPerBeat
        return min(
            maximumResidualCorrectionThresholdInBeats,
            max(
                minimumResidualCorrectionThresholdInBeats,
                beatDistanceForTimeTolerance
            )
        )
    }

    private static func minimumResidualCorrectionJump(
        secondsPerBeat: TimeInterval
    ) -> TimeInterval {
        max(
            minimumResidualCorrectionJumpSecondsFloor,
            minimumResidualCorrectionJumpInBeats * secondsPerBeat
        )
    }

    private static func maximumResidualCorrectionJump(
        secondsPerBeat: TimeInterval
    ) -> TimeInterval {
        max(
            minimumResidualCorrectionJumpSecondsFloor,
            maximumResidualCorrectionJumpInBeats * secondsPerBeat
        )
    }
}
