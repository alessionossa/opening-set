import Foundation

struct DeckSyncPlan: Equatable, Sendable {
    var tempoAdjustment: Double
    var phaseAlignedSeekTime: TimeInterval?
}

struct DeckSyncPlanner {
    struct Input: Sendable {
        var sourceDeckState: DeckState
        var targetDeckState: DeckState
        var sourceAnalysis: TrackTimingAnalysis?
        var targetAnalysis: TrackTimingAnalysis?
        var allowsPhaseAlignment: Bool

        init(
            sourceDeckState: DeckState,
            targetDeckState: DeckState,
            sourceAnalysis: TrackTimingAnalysis?,
            targetAnalysis: TrackTimingAnalysis?,
            allowsPhaseAlignment: Bool = true
        ) {
            self.sourceDeckState = sourceDeckState
            self.targetDeckState = targetDeckState
            self.sourceAnalysis = sourceAnalysis
            self.targetAnalysis = targetAnalysis
            self.allowsPhaseAlignment = allowsPhaseAlignment
        }
    }

    static func canSyncTempo(
        sourceDeckState: DeckState,
        targetDeckState: DeckState
    ) -> Bool {
        resolvedTempoAdjustment(
            sourceDeckState: sourceDeckState,
            targetDeckState: targetDeckState
        ) != nil
    }

    static func makePlan(for input: Input) -> DeckSyncPlan? {
        guard let tempoAdjustment = resolvedTempoAdjustment(
            sourceDeckState: input.sourceDeckState,
            targetDeckState: input.targetDeckState
        ) else {
            return nil
        }

        let phaseAlignedSeekTime: TimeInterval?
        if input.allowsPhaseAlignment,
           let sourceAnalysis = input.sourceAnalysis,
           let targetAnalysis = input.targetAnalysis {
            phaseAlignedSeekTime = resolvedPhaseAlignedSeekTime(
                sourceDeckState: input.sourceDeckState,
                targetDeckState: input.targetDeckState,
                sourceAnalysis: sourceAnalysis,
                targetAnalysis: targetAnalysis
            )
        } else {
            phaseAlignedSeekTime = nil
        }

        return DeckSyncPlan(
            tempoAdjustment: tempoAdjustment,
            phaseAlignedSeekTime: phaseAlignedSeekTime
        )
    }

    private static func resolvedTempoAdjustment(
        sourceDeckState: DeckState,
        targetDeckState: DeckState
    ) -> Double? {
        guard
            let sourceOriginalBPM = sourceDeckState.transport.bpm,
            sourceOriginalBPM.isFinite,
            sourceOriginalBPM > 0,
            let targetEffectiveBPM = targetDeckState.effectiveBPM,
            targetEffectiveBPM.isFinite,
            targetEffectiveBPM > 0
        else {
            return nil
        }

        let desiredPlaybackRate = targetEffectiveBPM / sourceOriginalBPM
        guard desiredPlaybackRate.isFinite, desiredPlaybackRate > 0 else {
            return nil
        }

        return DeckTransportState.tempoAdjustment(forPlaybackRate: desiredPlaybackRate)
    }

    private static func resolvedPhaseAlignedSeekTime(
        sourceDeckState: DeckState,
        targetDeckState: DeckState,
        sourceAnalysis: TrackTimingAnalysis,
        targetAnalysis: TrackTimingAnalysis
    ) -> TimeInterval? {
        guard
            let sourceBeatPhase = beatPhase(for: sourceDeckState.transport.currentTime, analysis: sourceAnalysis),
            let targetBeatPhase = beatPhase(for: targetDeckState.transport.currentTime, analysis: targetAnalysis)
        else {
            return nil
        }

        let sourceReferenceTime = clampedSeekTime(
            sourceDeckState.transport.currentTime,
            trackDuration: sourceDeckState.loadedTrack?.duration
        )

        let sourceNearNext = (sourceBeatPhase.nextBeatTime - sourceReferenceTime)
            <= (sourceReferenceTime - sourceBeatPhase.previousBeatTime)
        let targetNearNext = targetBeatPhase.fractionFromPrevious >= 0.5

        // Handle early/late button presses: when source/target are on opposite
        // beat halves, shift the source anchor beat to avoid wrong-side jumps.
        let anchorBeatTime: TimeInterval
        if sourceNearNext == targetNearNext {
            anchorBeatTime = sourceBeatPhase.previousBeatTime
        } else if sourceNearNext && !targetNearNext {
            anchorBeatTime = sourceBeatPhase.nextBeatTime
        } else {
            anchorBeatTime = sourceBeatPhase.previousBeatTime - sourceBeatPhase.secondsPerBeat
        }

        let baseCandidate = anchorBeatTime
            + (targetBeatPhase.fractionFromPrevious * sourceBeatPhase.secondsPerBeat)
        let candidates = [
            baseCandidate,
            baseCandidate - sourceBeatPhase.secondsPerBeat,
            baseCandidate + sourceBeatPhase.secondsPerBeat
        ].map {
            clampedSeekTime($0, trackDuration: sourceDeckState.loadedTrack?.duration)
        }

        return candidates.min(by: {
            abs($0 - sourceReferenceTime) < abs($1 - sourceReferenceTime)
        })
    }

    static func phaseDistance(
        sourceTime: TimeInterval,
        sourceAnalysis: TrackTimingAnalysis,
        targetTime: TimeInterval,
        targetAnalysis: TrackTimingAnalysis
    ) -> Double? {
        guard
            let sourcePhase = beatPhase(for: sourceTime, analysis: sourceAnalysis),
            let targetPhase = beatPhase(for: targetTime, analysis: targetAnalysis)
        else {
            return nil
        }

        return abs(circularDistance(
            sourcePhase.fractionFromPrevious,
            targetPhase.fractionFromPrevious
        ))
    }

    private static func beatPhase(
        for time: TimeInterval,
        analysis: TrackTimingAnalysis
    ) -> (
        previousBeatTime: TimeInterval,
        nextBeatTime: TimeInterval,
        fractionFromPrevious: Double,
        secondsPerBeat: TimeInterval
    )? {
        guard
            let secondsPerBeat = analysis.secondsPerBeat,
            secondsPerBeat.isFinite,
            secondsPerBeat > 0
        else {
            return nil
        }

        let clampedTime = max(0, time)
        let phaseOffset = TrackTimingAnalysis.normalizedPhaseOffset(
            analysis.beatGridPhaseOffset,
            secondsPerBeat: secondsPerBeat
        )
        let exactBeat = (clampedTime - phaseOffset) / secondsPerBeat
        guard exactBeat.isFinite else {
            return nil
        }

        let beatFloor = floor(exactBeat)
        let previousBeatTime = phaseOffset + (beatFloor * secondsPerBeat)
        let nextBeatTime = previousBeatTime + secondsPerBeat
        let fraction = exactBeat - beatFloor
        guard fraction.isFinite else {
            return nil
        }

        return (
            previousBeatTime: previousBeatTime,
            nextBeatTime: nextBeatTime,
            fractionFromPrevious: fraction,
            secondsPerBeat: secondsPerBeat
        )
    }

    private static func circularDistance(_ lhs: Double, _ rhs: Double) -> Double {
        var delta = lhs - rhs
        if delta > 0.5 {
            delta -= 1
        } else if delta < -0.5 {
            delta += 1
        }
        return delta
    }

    private static func clampedSeekTime(
        _ time: TimeInterval,
        trackDuration: TimeInterval?
    ) -> TimeInterval {
        let clampedLower = max(0, time)

        guard
            let trackDuration,
            trackDuration.isFinite,
            trackDuration > 0
        else {
            return clampedLower
        }

        return min(clampedLower, trackDuration)
    }
}
