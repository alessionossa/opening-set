import Foundation

@MainActor
final class MockTwoDeckAudioEngine: TwoDeckAudioEngine {
    private struct DeckScratchRuntime {
        var controller = PositionScratchController()
        var scratchTarget = ScratchTargetContractValue(offsetSeconds: 0)
    }

    private let stateStore: AudioEngineStateStore
    private let stateBroadcaster = AsyncStreamBroadcaster<AudioEngineSnapshot>()
    private let tickBroadcaster = AsyncStreamBroadcaster<AudioEngineTransportTick>()
    private let tickInterval: Duration
    private let dateProvider: @Sendable () -> Date

    private var scratchRuntimeByDeckID = Dictionary(
        uniqueKeysWithValues: DeckID.allCases.map { ($0, DeckScratchRuntime()) }
    )
    private var tickTask: Task<Void, Never>?
    private var lastTickDate: Date?

    private(set) var stateUpdatesSubscriptionCount = 0
    private(set) var transportTicksSubscriptionCount = 0

    var state: AudioEngineSnapshot {
        stateStore.snapshot
    }

    init(
        seedSnapshot: AudioEngineSnapshot = .empty,
        tickInterval: Duration = .milliseconds(100),
        dateProvider: @escaping @Sendable () -> Date = Date.init
    ) {
        self.stateStore = AudioEngineStateStore(
            seedDeckStates: seedSnapshot.deckStates,
            mixerState: seedSnapshot.mixerState
        )
        self.tickInterval = tickInterval
        self.dateProvider = dateProvider
        self.lastTickDate = dateProvider()

        startClock()
    }

    isolated deinit {
        tickTask?.cancel()
        stateBroadcaster.finish()
        tickBroadcaster.finish()
    }

    func stateUpdates() -> AsyncStream<AudioEngineSnapshot> {
        stateUpdatesSubscriptionCount += 1
        return stateBroadcaster.makeStream(initialValue: state)
    }

    func transportTicks() -> AsyncStream<AudioEngineTransportTick> {
        transportTicksSubscriptionCount += 1
        return tickBroadcaster.makeStream(initialValue: makeTick(date: dateProvider()))
    }

    func liveState() -> AudioEngineSnapshot {
        let now = dateProvider()
        if let lastTickDate {
            let dt = normalizedScratchDeltaTime(now.timeIntervalSince(lastTickDate))
            for deckID in DeckID.allCases {
                _ = processScratch(on: deckID, dt: dt, now: now)
            }
        }
        _ = stateStore.advanceClock(now: now)
        return stateStore.snapshot
    }

    func load(track: Track, on deckID: DeckID) async throws {
        stateStore.load(track: track, on: deckID)
        resetScratchRuntime(on: deckID)
        emitState()
    }

    func unload(deck deckID: DeckID) async {
        stateStore.unload(deck: deckID)
        resetScratchRuntime(on: deckID)
        emitState()
    }

    func setOperationalBPM(
        _ bpm: Double?,
        on deckID: DeckID,
        expectedTrackID: Track.ID?
    ) async {
        stateStore.setOperationalBPM(
            bpm,
            on: deckID,
            expectedTrackID: expectedTrackID
        )
        emitState()
    }

    func play(deck deckID: DeckID) async throws {
        try stateStore.play(deck: deckID, now: dateProvider())
        emitState()
    }

    func pause(deck deckID: DeckID) async {
        stateStore.pause(deck: deckID, now: dateProvider())
        resetScratchRuntime(on: deckID)
        emitState()
    }

    func cue(deck deckID: DeckID) async {
        stateStore.cue(deck: deckID, now: dateProvider())
        resetScratchRuntime(on: deckID)
        emitState()
    }

    func seek(deck deckID: DeckID, to time: TimeInterval) async throws -> AudioEngineTransportCommandResult {
        let result = try stateStore.seek(deck: deckID, to: time, now: dateProvider())
        adoptScratchRuntimeIfNeeded(on: deckID)
        emitState()
        return result
    }

    func jump(deck deckID: DeckID, by jump: DeckTransportJump) async throws -> AudioEngineTransportCommandResult {
        let result = try stateStore.jump(deck: deckID, by: jump, now: dateProvider())
        adoptScratchRuntimeIfNeeded(on: deckID)
        emitState()
        return result
    }

    func setLoopRange(_ range: LoopRange, on deckID: DeckID) async throws -> AudioEngineTransportCommandResult {
        let result = try stateStore.setLoopRange(range, on: deckID, now: dateProvider())
        adoptScratchRuntimeIfNeeded(on: deckID)
        emitState()
        return result
    }

    func setLoopEnabled(_ isEnabled: Bool, on deckID: DeckID) async throws -> AudioEngineTransportCommandResult {
        let result = try stateStore.setLoopEnabled(isEnabled, on: deckID, now: dateProvider())
        adoptScratchRuntimeIfNeeded(on: deckID)
        emitState()
        return result
    }

    func clearLoop(on deckID: DeckID) async throws -> AudioEngineTransportCommandResult {
        let result = try stateStore.clearLoop(on: deckID, now: dateProvider())
        adoptScratchRuntimeIfNeeded(on: deckID)
        emitState()
        return result
    }

    func setScratching(_ isScratching: Bool, on deckID: DeckID) async {
        let now = dateProvider()
        stateStore.setScratching(isScratching, on: deckID, now: now)

        guard
            let deckState = state.deckState(for: deckID),
            deckState.loadedTrack != nil,
            var scratchRuntime = scratchRuntimeByDeckID[deckID]
        else {
            emitState()
            return
        }

        if isScratching {
            scratchRuntime.controller.begin(
                wasPlaying: deckState.transport.playbackStatus == .playing,
                playbackRateWhenPlaying: deckState.transport.steadyPlaybackRate
            )
            scratchRuntime.scratchTarget = ScratchTargetContractValue(offsetSeconds: 0)
        } else if scratchRuntime.controller.isScratching {
            scratchRuntime.controller.end()
        }

        scratchRuntimeByDeckID[deckID] = scratchRuntime
        _ = processScratch(on: deckID, dt: 1 / 60, now: now)
        emitState()
    }

    func setScratchTarget(_ targetOffsetSeconds: Double, on deckID: DeckID) async {
        let now = dateProvider()
        let target = ScratchTargetContractValue(offsetSeconds: targetOffsetSeconds)
        stateStore.setScratchTarget(target.offsetSeconds, on: deckID, now: now)

        guard var scratchRuntime = scratchRuntimeByDeckID[deckID] else {
            return
        }

        scratchRuntime.scratchTarget = target
        scratchRuntimeByDeckID[deckID] = scratchRuntime
        _ = processScratch(on: deckID, dt: 1 / 60, now: now)
        emitState()
    }

    @available(*, deprecated, message: "Use setScratchTarget(_:on:).")
    func setScratchDelta(_ delta: Double, on deckID: DeckID) async {
        let now = dateProvider()
        let normalizedDelta = ScratchTargetContract.sanitize(delta)
        stateStore.setScratchDelta(normalizedDelta, on: deckID, now: now)

        guard
            var scratchRuntime = scratchRuntimeByDeckID[deckID]
        else {
            return
        }

        scratchRuntime.scratchTarget = ScratchTargetContractValue(
            offsetSeconds: scratchRuntime.scratchTarget.offsetSeconds + normalizedDelta
        )
        scratchRuntimeByDeckID[deckID] = scratchRuntime
        _ = processScratch(on: deckID, dt: 1 / 60, now: now)
        emitState()
    }

    func setCrossfader(_ value: Double) async {
        stateStore.setCrossfader(value)
        emitState()
    }

    func setTempoAdjustment(_ value: Double, on deckID: DeckID) async {
        let now = dateProvider()
        stateStore.setTempoAdjustment(value, on: deckID, now: now)
        if var scratchRuntime = scratchRuntimeByDeckID[deckID] {
            scratchRuntime.controller.setPlayingReleaseRate(
                state.deckState(for: deckID)?.transport.steadyPlaybackRate ?? 1
            )
            scratchRuntimeByDeckID[deckID] = scratchRuntime
        }
        emitState()
    }

    func setChannelLevel(_ value: Double, on deckID: DeckID) async {
        stateStore.setChannelLevel(value, on: deckID)
        emitState()
    }

    func setEQ(_ value: Double, band: MixerEQBand, on deckID: DeckID) async {
        stateStore.setEQ(value, band: band, on: deckID)
        emitState()
    }

    private func startClock() {
        tickTask?.cancel()
        let tickInterval = self.tickInterval

        tickTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: tickInterval)
                self?.handleTick()
            }
        }
    }

    private func handleTick() {
        let now = dateProvider()
        let dt: TimeInterval
        if let lastTickDate {
            dt = normalizedScratchDeltaTime(now.timeIntervalSince(lastTickDate))
        } else {
            dt = 1 / 60
        }
        lastTickDate = now

        var didScratchSync = false
        for deckID in DeckID.allCases {
            if processScratch(on: deckID, dt: dt, now: now) {
                didScratchSync = true
            }
        }

        let didChange = stateStore.advanceClock(now: now)

        if didChange || didScratchSync {
            stateBroadcaster.yield(state)
        }

        tickBroadcaster.yield(makeTick(date: now))
    }

    private func processScratch(
        on deckID: DeckID,
        dt: TimeInterval,
        now: Date
    ) -> Bool {
        guard var scratchRuntime = scratchRuntimeByDeckID[deckID] else {
            return false
        }
        guard
            let deckState = state.deckState(for: deckID),
            deckState.loadedTrack != nil
        else {
            scratchRuntimeByDeckID[deckID] = DeckScratchRuntime()
            return false
        }

        let stepDt = normalizedScratchDeltaTime(dt)
        let currentTime = deckState.transport.currentTime
        let nominalSampleRate = 44_100.0
        let nominalFrameCount = max(1, Int((stepDt * nominalSampleRate).rounded()))
        scratchRuntime.controller.configureRenderCadence(
            frameCount: nominalFrameCount,
            sampleRate: nominalSampleRate
        )

        if scratchRuntime.controller.isScratching {
            let rate = scratchRuntime.controller.process(
                scratchTargetOffset: scratchRuntime.scratchTarget.offsetSeconds,
                dt: stepDt
            )

            let rawNextTime = currentTime + (rate * stepDt)
            stateStore.syncRenderedTransport(
                currentTime: rawNextTime,
                playbackRate: rate,
                isScratchAudible: scratchRuntime.controller.isScratchAudible,
                on: deckID,
                now: now
            )
            if let syncedTime = state.deckState(for: deckID)?.transport.currentTime,
               abs(syncedTime - rawNextTime) > 0.000_5 {
                scratchRuntime.controller.adoptTransportPosition(preservingRate: rate)
            }
            scratchRuntimeByDeckID[deckID] = scratchRuntime
            return true
        }

        if scratchRuntime.controller.isReleasing {
            let rate = scratchRuntime.controller.releaseRate(dt: stepDt)
            let rawNextTime = currentTime + (rate * stepDt)
            stateStore.syncRenderedTransport(
                currentTime: rawNextTime,
                playbackRate: rate,
                isScratchAudible: scratchRuntime.controller.isScratchAudible,
                on: deckID,
                now: now
            )
            if let syncedTime = state.deckState(for: deckID)?.transport.currentTime,
               abs(syncedTime - rawNextTime) > 0.000_5 {
                scratchRuntime.controller.adoptTransportPosition(preservingRate: rate)
            }
            scratchRuntimeByDeckID[deckID] = scratchRuntime
            return true
        }

        scratchRuntimeByDeckID[deckID] = scratchRuntime

        if deckState.transport.isScratching {
            stateStore.syncRenderedTransport(
                currentTime: currentTime,
                playbackRate: deckState.transport.playbackRate,
                isScratchAudible: false,
                on: deckID,
                now: now
            )
            return true
        }

        return false
    }

    private func adoptScratchRuntimeIfNeeded(on deckID: DeckID) {
        guard
            var scratchRuntime = scratchRuntimeByDeckID[deckID],
            let deckState = state.deckState(for: deckID)
        else {
            return
        }

        guard scratchRuntime.controller.isScratchAudible || deckState.transport.isScratching else {
            return
        }

        scratchRuntime.controller.adoptTransportPosition(
            preservingRate: deckState.transport.playbackRate
        )
        scratchRuntimeByDeckID[deckID] = scratchRuntime
    }

    private func resetScratchRuntime(on deckID: DeckID) {
        scratchRuntimeByDeckID[deckID] = DeckScratchRuntime()
    }

    private func normalizedScratchDeltaTime(_ deltaTime: TimeInterval) -> TimeInterval {
        guard deltaTime.isFinite else {
            return 1 / 60
        }

        return max(1 / 240, min(0.2, deltaTime))
    }

    private func emitState() {
        let now = dateProvider()
        stateBroadcaster.yield(state)
        tickBroadcaster.yield(makeTick(date: now))
    }

    private func makeTick(date: Date) -> AudioEngineTransportTick {
        let deckTimes = Dictionary(uniqueKeysWithValues: state.deckStates.map { deckState in
            (deckState.deckID, deckState.transport.currentTime)
        })

        return AudioEngineTransportTick(
            timestamp: date.timeIntervalSince1970,
            deckTimes: deckTimes
        )
    }
}
