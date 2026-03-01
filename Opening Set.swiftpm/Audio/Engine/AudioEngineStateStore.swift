import Foundation

@MainActor
final class AsyncStreamBroadcaster<Value: Sendable> {
    private var continuations: [UUID: AsyncStream<Value>.Continuation] = [:]

    func makeStream(initialValue: Value? = nil) -> AsyncStream<Value> {
        let streamID = UUID()

        return AsyncStream { continuation in
            continuations[streamID] = continuation

            if let initialValue {
                continuation.yield(initialValue)
            }

            continuation.onTermination = { [weak self] _ in
                Task { @MainActor in
                    self?.continuations.removeValue(forKey: streamID)
                }
            }
        }
    }

    func yield(_ value: Value) {
        for continuation in continuations.values {
            continuation.yield(value)
        }
    }

    func finish() {
        for continuation in continuations.values {
            continuation.finish()
        }
        continuations.removeAll()
    }
}

@MainActor
final class AudioEngineStateStore {
    private struct DeckRuntimeState {
        var deckState: DeckState
        var playheadAnchor: TimeInterval
        var playbackStartDate: Date?
    }

    private var runtimeByDeckID: [DeckID: DeckRuntimeState]
    private(set) var mixerState: MixerState

    init(seedDeckStates: [DeckState], mixerState: MixerState) {
        let seededByDeck = Dictionary(uniqueKeysWithValues: seedDeckStates.map { ($0.deckID, $0) })

        self.runtimeByDeckID = Dictionary(uniqueKeysWithValues: DeckID.allCases.map { deckID in
            let seededState = seededByDeck[deckID] ?? DeckState(deckID: deckID)
            let currentTime = max(0, seededState.transport.currentTime)
            let tempoAdjustment = DeckTransportState.clampedTempoAdjustment(
                seededState.transport.tempoAdjustment
            )
            let normalizedTransport = DeckTransportState(
                playbackStatus: seededState.transport.playbackStatus,
                currentTime: currentTime,
                playbackRate: seededState.transport.playbackStatus == .playing
                    ? DeckTransportState.playbackRate(forTempoAdjustment: tempoAdjustment)
                    : 1,
                tempoAdjustment: tempoAdjustment,
                isScratching: false,
                cuePoint: seededState.transport.cuePoint,
                bpm: seededState.transport.bpm,
                loopState: seededState.transport.loopState
            )
            let deckState = DeckState(
                deckID: deckID,
                loadedTrack: seededState.loadedTrack,
                transport: normalizedTransport
            )

            return (
                deckID,
                DeckRuntimeState(
                    deckState: deckState,
                    playheadAnchor: currentTime,
                    playbackStartDate: nil
                )
            )
        })

        self.mixerState = mixerState
    }

    var snapshot: AudioEngineSnapshot {
        AudioEngineSnapshot(
            deckStates: deckStates,
            mixerState: mixerState
        )
    }

    var deckStates: [DeckState] {
        DeckID.allCases.compactMap { runtimeByDeckID[$0]?.deckState }
    }

    func load(track: Track, on deckID: DeckID) {
        updateDeck(deckID) { runtime in
            runtime.deckState.loadedTrack = track
            runtime.deckState.transport.playbackStatus = .stopped
            runtime.deckState.transport.currentTime = 0
            runtime.deckState.transport.playbackRate = 1
            runtime.deckState.transport.tempoAdjustment = 0
            runtime.deckState.transport.isScratching = false
            runtime.deckState.transport.cuePoint = 0
            runtime.deckState.transport.bpm = nil
            runtime.deckState.transport.loopState = .inactive
            runtime.playheadAnchor = 0
            runtime.playbackStartDate = nil
        }
    }

    func unload(deck deckID: DeckID) {
        updateDeck(deckID) { runtime in
            runtime.deckState.loadedTrack = nil
            runtime.deckState.transport = .idle
            runtime.playheadAnchor = 0
            runtime.playbackStartDate = nil
        }
    }

    func play(deck deckID: DeckID, now: Date) throws {
        try updateDeckThrowing(deckID) { runtime in
            guard runtime.deckState.loadedTrack != nil else {
                throw AudioEngineError.deckNotLoaded(deckID)
            }

            runtime.deckState.transport.currentTime = clampedTime(
                runtime.deckState.transport.currentTime,
                duration: runtime.deckState.loadedTrack?.duration
            )

            if let duration = runtime.deckState.loadedTrack?.duration,
               duration > 0,
               runtime.deckState.transport.currentTime >= duration {
                runtime.deckState.transport.currentTime = 0
            }

            runtime.deckState.transport.currentTime = normalizedTransportTime(
                runtime.deckState.transport.currentTime,
                runtime: runtime
            )

            if !runtime.deckState.transport.isScratching {
                runtime.deckState.transport.playbackRate = runtime.deckState.transport.steadyPlaybackRate
            }

            runtime.playheadAnchor = runtime.deckState.transport.currentTime
            runtime.playbackStartDate = now
            runtime.deckState.transport.playbackStatus = .playing
        }
    }

    func pause(deck deckID: DeckID, now: Date) {
        updateDeck(deckID) { runtime in
            guard runtime.deckState.transport.playbackStatus == .playing else { return }

            let currentTime = resolvedCurrentTime(for: runtime, at: now)
            runtime.deckState.transport.currentTime = currentTime
            runtime.deckState.transport.playbackStatus = .paused
            runtime.deckState.transport.playbackRate = 1
            runtime.deckState.transport.isScratching = false
            runtime.playheadAnchor = currentTime
            runtime.playbackStartDate = nil
        }
    }

    func cue(deck deckID: DeckID, now: Date) {
        updateDeck(deckID) { runtime in
            let cuePoint = runtime.deckState.transport.cuePoint ?? 0
            let clampedCue = normalizedTransportTime(cuePoint, runtime: runtime)
            let wasPlaying = runtime.deckState.transport.playbackStatus == .playing

            applyTransportTime(clampedCue, now: now, runtime: &runtime)

            guard !wasPlaying else { return }

            if runtime.deckState.loadedTrack != nil {
                runtime.deckState.transport.playbackStatus = .paused
            } else {
                runtime.deckState.transport.playbackStatus = .stopped
            }

            runtime.deckState.transport.playbackRate = 1
            runtime.deckState.transport.isScratching = false
        }
    }

    func seek(deck deckID: DeckID, to time: TimeInterval, now: Date) throws -> AudioEngineTransportCommandResult {
        var commandResult: AudioEngineTransportCommandResult?

        try updateDeckThrowing(deckID) { runtime in
            _ = try requireLoadedTrack(for: deckID, runtime: runtime)

            let previousTime = resolvedCurrentTime(for: runtime, at: now)
            let nextTime = normalizedTransportTime(time, runtime: runtime)

            applyTransportTime(nextTime, now: now, runtime: &runtime)
            commandResult = makeCommandResult(
                deckID: deckID,
                previousTime: previousTime,
                runtime: runtime
            )
        }

        return commandResult ?? fallbackCommandResult(for: deckID)
    }

    func jump(deck deckID: DeckID, by jump: DeckTransportJump, now: Date) throws -> AudioEngineTransportCommandResult {
        var commandResult: AudioEngineTransportCommandResult?

        try updateDeckThrowing(deckID) { runtime in
            _ = try requireLoadedTrack(for: deckID, runtime: runtime)

            let previousTime = resolvedCurrentTime(for: runtime, at: now)
            let jumpTarget: TimeInterval

            switch jump {
            case .checkpoint(let checkpoint):
                jumpTarget = checkpoint.time
            case .beats(let beats):
                let bpm = try resolveBPM(for: deckID, runtime: runtime)
                let secondsPerBeat = 60 / bpm
                jumpTarget = previousTime + (Double(beats) * secondsPerBeat)
            case .phrases(let phrases):
                let bpm = try resolveBPM(for: deckID, runtime: runtime)
                let secondsPerBeat = 60 / bpm
                let beatDelta = Double(phrases) * Double(DeckTransportJump.beatsPerPhrase)
                jumpTarget = previousTime + (beatDelta * secondsPerBeat)
            }

            let nextTime = normalizedTransportTime(jumpTarget, runtime: runtime)
            applyTransportTime(nextTime, now: now, runtime: &runtime)
            commandResult = makeCommandResult(
                deckID: deckID,
                previousTime: previousTime,
                runtime: runtime
            )
        }

        return commandResult ?? fallbackCommandResult(for: deckID)
    }

    func setLoopRange(
        _ range: LoopRange,
        on deckID: DeckID,
        now: Date
    ) throws -> AudioEngineTransportCommandResult {
        var commandResult: AudioEngineTransportCommandResult?

        try updateDeckThrowing(deckID) { runtime in
            let track = try requireLoadedTrack(for: deckID, runtime: runtime)
            guard isLoopRangeValid(range, duration: track.duration) else {
                throw AudioEngineError.loopRangeOutOfBounds(
                    deckID: deckID,
                    range: range,
                    duration: track.duration
                )
            }

            let previousTime = resolvedCurrentTime(for: runtime, at: now)
            runtime.deckState.transport.loopState.range = range

            let nextTime: TimeInterval
            if runtime.deckState.transport.loopState.isEnabled {
                nextTime = wrappedLoopTime(previousTime, range: range)
            } else {
                nextTime = clampedTime(previousTime, duration: track.duration)
            }

            applyTransportTime(nextTime, now: now, runtime: &runtime)
            commandResult = makeCommandResult(
                deckID: deckID,
                previousTime: previousTime,
                runtime: runtime
            )
        }

        return commandResult ?? fallbackCommandResult(for: deckID)
    }

    func setLoopEnabled(
        _ isEnabled: Bool,
        on deckID: DeckID,
        now: Date
    ) throws -> AudioEngineTransportCommandResult {
        var commandResult: AudioEngineTransportCommandResult?

        try updateDeckThrowing(deckID) { runtime in
            let track = try requireLoadedTrack(for: deckID, runtime: runtime)
            let previousTime = resolvedCurrentTime(for: runtime, at: now)

            if isEnabled {
                guard let range = runtime.deckState.transport.loopState.range else {
                    throw AudioEngineError.loopRangeNotSet(deckID)
                }
                guard isLoopRangeValid(range, duration: track.duration) else {
                    throw AudioEngineError.loopRangeOutOfBounds(
                        deckID: deckID,
                        range: range,
                        duration: track.duration
                    )
                }
                runtime.deckState.transport.loopState.isEnabled = true
                let nextTime = wrappedLoopTime(previousTime, range: range)
                applyTransportTime(nextTime, now: now, runtime: &runtime)
            } else {
                runtime.deckState.transport.loopState.isEnabled = false
                let nextTime = clampedTime(previousTime, duration: track.duration)
                applyTransportTime(nextTime, now: now, runtime: &runtime)
            }

            commandResult = makeCommandResult(
                deckID: deckID,
                previousTime: previousTime,
                runtime: runtime
            )
        }

        return commandResult ?? fallbackCommandResult(for: deckID)
    }

    func clearLoop(on deckID: DeckID, now: Date) throws -> AudioEngineTransportCommandResult {
        var commandResult: AudioEngineTransportCommandResult?

        try updateDeckThrowing(deckID) { runtime in
            let track = try requireLoadedTrack(for: deckID, runtime: runtime)
            let previousTime = resolvedCurrentTime(for: runtime, at: now)

            runtime.deckState.transport.loopState = .inactive
            let nextTime = clampedTime(previousTime, duration: track.duration)
            applyTransportTime(nextTime, now: now, runtime: &runtime)
            commandResult = makeCommandResult(
                deckID: deckID,
                previousTime: previousTime,
                runtime: runtime
            )
        }

        return commandResult ?? fallbackCommandResult(for: deckID)
    }

    func setScratching(
        _ isScratching: Bool,
        on deckID: DeckID,
        now: Date
    ) {
        updateDeck(deckID) { runtime in
            guard runtime.deckState.loadedTrack != nil else { return }

            let currentTime = resolvedCurrentTime(for: runtime, at: now)
            applyTransportTime(currentTime, now: now, runtime: &runtime)

            if isScratching {
                runtime.deckState.transport.isScratching = true
                runtime.deckState.transport.playbackRate = 0
                runtime.playbackStartDate = now
                return
            }
        }
    }

    func setScratchTarget(
        _ _: Double,
        on deckID: DeckID,
        now _: Date
    ) {
        updateDeck(deckID) { runtime in
            guard runtime.deckState.loadedTrack != nil else { return }
            guard runtime.deckState.transport.isScratching else { return }
        }
    }

    @available(*, deprecated, message: "Use setScratchTarget(_:on:now:).")
    func setScratchDelta(
        _ delta: Double,
        on deckID: DeckID,
        now: Date
    ) {
        setScratchTarget(delta, on: deckID, now: now)
    }

    func syncRenderedTransport(
        currentTime: TimeInterval,
        playbackRate: Double,
        isScratchAudible: Bool,
        on deckID: DeckID,
        now: Date
    ) {
        updateDeck(deckID) { runtime in
            guard runtime.deckState.loadedTrack != nil else { return }

            runtime.deckState.transport.currentTime = normalizedTransportTime(
                currentTime,
                runtime: runtime
            )
            runtime.deckState.transport.playbackRate = normalizedRate(
                playbackRate,
                for: runtime.deckState.transport.playbackStatus,
                isScratching: isScratchAudible
            )
            runtime.deckState.transport.isScratching = isScratchAudible
            runtime.playheadAnchor = runtime.deckState.transport.currentTime

            if runtime.deckState.transport.playbackStatus == .playing || isScratchAudible {
                runtime.playbackStartDate = now
            } else {
                runtime.playbackStartDate = nil
            }
        }
    }

    func setCrossfader(_ value: Double) {
        mixerState.crossfader = max(-1, min(1, value))
    }

    func setTempoAdjustment(
        _ value: Double,
        on deckID: DeckID,
        now: Date
    ) {
        updateDeck(deckID) { runtime in
            guard runtime.deckState.loadedTrack != nil else { return }

            let currentTime = resolvedCurrentTime(for: runtime, at: now)
            applyTransportTime(currentTime, now: now, runtime: &runtime)

            runtime.deckState.transport.tempoAdjustment = DeckTransportState.clampedTempoAdjustment(value)

            let shouldApplySteadyRate = runtime.deckState.transport.playbackStatus == .playing
                && !runtime.deckState.transport.isScratching
            if shouldApplySteadyRate {
                runtime.deckState.transport.playbackRate = runtime.deckState.transport.steadyPlaybackRate
            }
        }
    }

    func setChannelLevel(_ value: Double, on deckID: DeckID) {
        let clamped = max(0, min(1, value))

        switch deckID {
        case .deckA:
            mixerState.channelA.level = clamped
        case .deckB:
            mixerState.channelB.level = clamped
        }
    }

    func setEQ(_ value: Double, band: MixerEQBand, on deckID: DeckID) {
        let clamped = max(0, min(1, value))

        switch (deckID, band) {
        case (.deckA, .low):
            mixerState.channelA.lowEQ = clamped
        case (.deckA, .mid):
            mixerState.channelA.midEQ = clamped
        case (.deckA, .high):
            mixerState.channelA.highEQ = clamped
        case (.deckB, .low):
            mixerState.channelB.lowEQ = clamped
        case (.deckB, .mid):
            mixerState.channelB.midEQ = clamped
        case (.deckB, .high):
            mixerState.channelB.highEQ = clamped
        }
    }

    func setOperationalBPM(
        _ bpm: Double?,
        on deckID: DeckID,
        expectedTrackID: Track.ID?
    ) {
        updateDeck(deckID) { runtime in
            guard runtime.deckState.loadedTrack != nil else {
                runtime.deckState.transport.bpm = nil
                return
            }

            if let expectedTrackID,
               runtime.deckState.loadedTrack?.id != expectedTrackID {
                return
            }

            runtime.deckState.transport.bpm = normalizedBPM(bpm)
        }
    }

    @discardableResult
    func advanceClock(now: Date) -> Bool {
        var didChange = false

        for deckID in DeckID.allCases {
            updateDeck(deckID) { runtime in
                let isPlaying = runtime.deckState.transport.playbackStatus == .playing
                let isScratchActive = runtime.deckState.transport.isScratching
                guard isPlaying else { return }
                guard !isScratchActive else { return }

                let previousTime = runtime.deckState.transport.currentTime
                let currentTime = resolvedCurrentTime(for: runtime, at: now)

                if previousTime != currentTime {
                    runtime.deckState.transport.currentTime = currentTime
                    didChange = true
                }

                if shouldStopAtTrackEnd(runtime: runtime, currentTime: currentTime) {
                    let duration = runtime.deckState.loadedTrack?.duration ?? currentTime
                    runtime.deckState.transport.playbackStatus = .stopped
                    runtime.deckState.transport.playbackRate = 1
                    runtime.deckState.transport.isScratching = false
                    runtime.playbackStartDate = nil
                    runtime.playheadAnchor = duration
                    didChange = true
                }
            }
        }

        return didChange
    }

    private func resolvedCurrentTime(for runtime: DeckRuntimeState, at now: Date) -> TimeInterval {
        let baseTime = resolvedBaseCurrentTime(for: runtime, at: now)
        return normalizedTransportTime(baseTime, runtime: runtime)
    }

    private func resolvedBaseCurrentTime(for runtime: DeckRuntimeState, at now: Date) -> TimeInterval {
        let canResolveTime = runtime.deckState.transport.playbackStatus == .playing
            || runtime.deckState.transport.isScratching
        guard canResolveTime,
              let playbackStartDate = runtime.playbackStartDate else {
            return clampedTime(runtime.deckState.transport.currentTime, duration: runtime.deckState.loadedTrack?.duration)
        }

        let elapsed = max(0, now.timeIntervalSince(playbackStartDate))
        let rawTime = runtime.playheadAnchor + (elapsed * runtime.deckState.transport.playbackRate)
        return clampedTime(rawTime, duration: runtime.deckState.loadedTrack?.duration)
    }

    private func shouldStopAtTrackEnd(
        runtime: DeckRuntimeState,
        currentTime: TimeInterval
    ) -> Bool {
        guard activeLoopRange(for: runtime) == nil else {
            return false
        }
        guard let duration = runtime.deckState.loadedTrack?.duration, duration > 0 else {
            return false
        }
        guard runtime.deckState.transport.playbackRate >= 0 else {
            return false
        }
        return currentTime >= duration
    }

    private func normalizedTransportTime(
        _ value: TimeInterval,
        runtime: DeckRuntimeState
    ) -> TimeInterval {
        let bounded = clampedTime(value, duration: runtime.deckState.loadedTrack?.duration)
        guard let range = activeLoopRange(for: runtime) else {
            return bounded
        }
        return wrappedLoopTime(bounded, range: range)
    }

    private func wrappedLoopTime(_ value: TimeInterval, range: LoopRange) -> TimeInterval {
        let loopDuration = range.duration
        guard loopDuration > 0 else {
            return range.startTime
        }

        var offset = (value - range.startTime).truncatingRemainder(dividingBy: loopDuration)
        if offset < 0 {
            offset += loopDuration
        }

        return range.startTime + offset
    }

    private func activeLoopRange(for runtime: DeckRuntimeState) -> LoopRange? {
        guard runtime.deckState.transport.loopState.isEnabled else {
            return nil
        }
        guard let range = runtime.deckState.transport.loopState.range else {
            return nil
        }
        guard let duration = runtime.deckState.loadedTrack?.duration else {
            return nil
        }
        guard isLoopRangeValid(range, duration: duration) else {
            return nil
        }
        return range
    }

    private func isLoopRangeValid(_ range: LoopRange, duration: TimeInterval) -> Bool {
        guard duration > 0 else {
            return false
        }
        return range.startTime >= 0
            && range.startTime < range.endTime
            && range.startTime < duration
            && range.endTime <= duration
    }

    private func applyTransportTime(
        _ time: TimeInterval,
        now: Date,
        runtime: inout DeckRuntimeState
    ) {
        runtime.deckState.transport.currentTime = time
        runtime.playheadAnchor = time

        if runtime.deckState.transport.playbackStatus == .playing
            || runtime.deckState.transport.isScratching {
            runtime.playbackStartDate = now
        } else {
            runtime.playbackStartDate = nil
        }
    }

    private func makeCommandResult(
        deckID: DeckID,
        previousTime: TimeInterval,
        runtime: DeckRuntimeState
    ) -> AudioEngineTransportCommandResult {
        AudioEngineTransportCommandResult(
            deckID: deckID,
            previousTime: previousTime,
            currentTime: runtime.deckState.transport.currentTime,
            playbackStatus: runtime.deckState.transport.playbackStatus,
            loopState: runtime.deckState.transport.loopState
        )
    }

    private func fallbackCommandResult(for deckID: DeckID) -> AudioEngineTransportCommandResult {
        guard let runtime = runtimeByDeckID[deckID] else {
            return AudioEngineTransportCommandResult(
                deckID: deckID,
                previousTime: 0,
                currentTime: 0,
                playbackStatus: .stopped,
                loopState: .inactive
            )
        }

        return AudioEngineTransportCommandResult(
            deckID: deckID,
            previousTime: runtime.deckState.transport.currentTime,
            currentTime: runtime.deckState.transport.currentTime,
            playbackStatus: runtime.deckState.transport.playbackStatus,
            loopState: runtime.deckState.transport.loopState
        )
    }

    private func requireLoadedTrack(
        for deckID: DeckID,
        runtime: DeckRuntimeState
    ) throws -> Track {
        guard let track = runtime.deckState.loadedTrack else {
            throw AudioEngineError.deckNotLoaded(deckID)
        }
        return track
    }

    private func resolveBPM(
        for deckID: DeckID,
        runtime: DeckRuntimeState
    ) throws -> Double {
        guard let bpm = runtime.deckState.resolvedBPM, bpm > 0 else {
            throw AudioEngineError.missingBPMForJump(deckID)
        }
        return bpm
    }

    private func clampedTime(_ value: TimeInterval, duration: TimeInterval?) -> TimeInterval {
        let bounded = max(0, value)
        guard let duration else {
            return bounded
        }
        return min(duration, bounded)
    }

    private func normalizedBPM(_ bpm: Double?) -> Double? {
        guard let bpm,
              bpm.isFinite,
              bpm > 0 else {
            return nil
        }

        return bpm
    }

    private func normalizedRate(
        _ rate: Double,
        for playbackStatus: DeckPlaybackStatus,
        isScratching: Bool = false
    ) -> Double {
        if isScratching {
            guard rate.isFinite else {
                return 0
            }
            return max(-4, min(4, rate))
        }

        guard playbackStatus == .playing else {
            return 1
        }

        guard rate.isFinite else {
            return 1
        }

        return max(-4, min(4, rate))
    }

    private func updateDeck(_ deckID: DeckID, mutate: (inout DeckRuntimeState) -> Void) {
        guard var runtime = runtimeByDeckID[deckID] else { return }
        mutate(&runtime)
        runtimeByDeckID[deckID] = runtime
    }

    private func updateDeckThrowing(
        _ deckID: DeckID,
        mutate: (inout DeckRuntimeState) throws -> Void
    ) throws {
        guard var runtime = runtimeByDeckID[deckID] else { return }
        try mutate(&runtime)
        runtimeByDeckID[deckID] = runtime
    }
}
