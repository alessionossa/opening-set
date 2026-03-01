import AVFoundation
import Foundation

@MainActor
final class AVFoundationTwoDeckAudioEngine: TwoDeckAudioEngine {
    private final class TrackPCMData: @unchecked Sendable {
        let channelSamples: [[Float]]
        let sampleRate: Double

        init(channelSamples: [[Float]], sampleRate: Double) {
            self.channelSamples = channelSamples
            self.sampleRate = sampleRate
        }

        var channelCount: Int {
            channelSamples.count
        }

        var frameCount: Int {
            channelSamples.first?.count ?? 0
        }
    }

    private final class DeckRenderState: @unchecked Sendable {
        struct TransportSnapshot: Sendable {
            var currentTime: TimeInterval
            var playbackRate: Double
            var isScratchAudible: Bool
        }

        private enum ScratchIntent: Sendable {
            case begin(wasPlaying: Bool)
            case end
        }

        private struct LoopFrameRange {
            var startFrame: Double
            var endFrame: Double

            var duration: Double {
                endFrame - startFrame
            }
        }

        private let lock = NSLock()

        private var trackData: TrackPCMData?
        private var playheadFrame: Double = 0
        private var playbackRate: Double = 1
        private var isTransportPlaying = false
        private var loopRange: LoopFrameRange?
        private var loopEnabled = false
        private var scratchController = PositionScratchController()
        private var isScratchTouchActive = false
        private var pendingScratchIntent: ScratchIntent?
        private var scratchTargetOffset: Double = 0
        private var pendingScratchAdoption = false
        private var lastRenderedRate: Double = 1
        private var lastScratchAudible = false

        func configureTrack(_ trackData: TrackPCMData) {
            lock.lock()
            self.trackData = trackData
            playheadFrame = 0
            playbackRate = 1
            isTransportPlaying = false
            loopRange = nil
            loopEnabled = false
            scratchController = PositionScratchController()
            isScratchTouchActive = false
            pendingScratchIntent = nil
            scratchTargetOffset = 0
            pendingScratchAdoption = false
            lastRenderedRate = 1
            lastScratchAudible = false
            lock.unlock()
        }

        func clear() {
            lock.lock()
            trackData = nil
            playheadFrame = 0
            playbackRate = 1
            isTransportPlaying = false
            loopRange = nil
            loopEnabled = false
            scratchController = PositionScratchController()
            isScratchTouchActive = false
            pendingScratchIntent = nil
            scratchTargetOffset = 0
            pendingScratchAdoption = false
            lastRenderedRate = 1
            lastScratchAudible = false
            lock.unlock()
        }

        func setPlayhead(time: TimeInterval) {
            lock.lock()
            defer { lock.unlock() }

            guard let trackData else {
                playheadFrame = 0
                return
            }

            let maxFrame = max(0, trackData.frameCount - 1)
            let candidate = max(0, time) * trackData.sampleRate
            let clamped = min(Double(maxFrame), candidate)
            playheadFrame = normalizedFrame(
                clamped,
                frameCount: trackData.frameCount,
                loopRange: loopEnabled ? loopRange : nil
            )

            guard isScratchLifecycleActive else {
                return
            }

            pendingScratchAdoption = true
        }

        func setPlaybackRate(_ rate: Double) {
            lock.lock()
            if rate.isFinite {
                playbackRate = max(-4, min(4, rate))
            } else {
                playbackRate = 1
            }
            scratchController.setPlayingReleaseRate(playbackRate)
            lock.unlock()
        }

        func setTransportPlaying(_ isPlaying: Bool) {
            lock.lock()
            isTransportPlaying = isPlaying
            lock.unlock()
        }

        func setScratching(_ isScratching: Bool, wasPlaying: Bool) {
            lock.lock()
            defer { lock.unlock() }

            guard trackData != nil else { return }

            if isScratching {
                isScratchTouchActive = true
                pendingScratchIntent = .begin(wasPlaying: wasPlaying)
                scratchTargetOffset = 0
                return
            }

            isScratchTouchActive = false
            pendingScratchIntent = .end
        }

        func setScratchTarget(_ targetOffsetSeconds: Double) {
            guard targetOffsetSeconds.isFinite else { return }

            lock.lock()
            defer { lock.unlock() }

            guard trackData != nil else { return }

            let canAcceptScratchDelta: Bool
            switch pendingScratchIntent {
            case .begin:
                canAcceptScratchDelta = true
            case .end, nil:
                canAcceptScratchDelta = isScratchTouchActive || scratchController.isScratching
            }
            guard canAcceptScratchDelta else { return }

            scratchTargetOffset = ScratchTargetContract.sanitize(targetOffsetSeconds)
        }

        @available(*, deprecated, message: "Use setScratchTarget(_:)")
        func addScratchDelta(_ delta: Double) {
            guard delta.isFinite else { return }

            lock.lock()
            defer { lock.unlock() }

            guard trackData != nil else { return }

            let canAcceptScratchDelta: Bool
            switch pendingScratchIntent {
            case .begin:
                canAcceptScratchDelta = true
            case .end, nil:
                canAcceptScratchDelta = isScratchTouchActive || scratchController.isScratching
            }
            guard canAcceptScratchDelta else { return }

            scratchTargetOffset = ScratchTargetContract.sanitize(
                scratchTargetOffset + delta
            )
        }

        func setLoop(range: LoopRange?, isEnabled: Bool) {
            lock.lock()
            defer { lock.unlock() }

            guard
                let range,
                let trackData,
                range.endTime > range.startTime,
                trackData.sampleRate > 0
            else {
                let previousPlayhead = playheadFrame
                loopRange = nil
                loopEnabled = false
                playheadFrame = normalizedFrame(
                    playheadFrame,
                    frameCount: trackData?.frameCount ?? 0,
                    loopRange: nil
                )
                markScratchAdoptionIfNeeded(previousPlayhead: previousPlayhead)
                return
            }

            let previousPlayhead = playheadFrame
            let maxFrame = Double(max(0, trackData.frameCount - 1))
            let startFrame = max(0, min(maxFrame, range.startTime * trackData.sampleRate))
            let endFrame = max(0, min(maxFrame, range.endTime * trackData.sampleRate))

            if endFrame > startFrame {
                loopRange = LoopFrameRange(
                    startFrame: startFrame,
                    endFrame: endFrame
                )
                loopEnabled = isEnabled
            } else {
                loopRange = nil
                loopEnabled = false
            }

            playheadFrame = normalizedFrame(
                playheadFrame,
                frameCount: trackData.frameCount,
                loopRange: loopEnabled ? loopRange : nil
            )
            markScratchAdoptionIfNeeded(previousPlayhead: previousPlayhead)
        }

        private var isScratchLifecycleActive: Bool {
            if isScratchTouchActive || scratchController.isScratchAudible {
                return true
            }

            if case .begin = pendingScratchIntent {
                return true
            }

            return false
        }

        private func markScratchAdoptionIfNeeded(previousPlayhead: Double) {
            guard isScratchLifecycleActive else {
                return
            }

            guard abs(playheadFrame - previousPlayhead) > 0.000_1 else {
                return
            }

            pendingScratchAdoption = true
        }

        func transportSnapshot() -> TransportSnapshot? {
            lock.lock()
            defer { lock.unlock() }

            guard let trackData, trackData.sampleRate > 0 else {
                return nil
            }

            return TransportSnapshot(
                currentTime: playheadFrame / trackData.sampleRate,
                playbackRate: lastRenderedRate,
                isScratchAudible: lastScratchAudible
            )
        }

        func render(
            frameCount: AUAudioFrameCount,
            audioBufferList: UnsafeMutablePointer<AudioBufferList>
        ) -> OSStatus {
            let outputBufferList = UnsafeMutableAudioBufferListPointer(audioBufferList)

            for index in outputBufferList.indices {
                guard let mData = outputBufferList[index].mData else { continue }
                let sampleCount = Int(outputBufferList[index].mDataByteSize) / MemoryLayout<Float>.stride
                let pointer = mData.assumingMemoryBound(to: Float.self)
                pointer.initialize(repeating: 0, count: sampleCount)
            }

            lock.lock()
            let trackData = self.trackData
            var playhead = playheadFrame
            let basePlaybackRate = playbackRate
            let isTransportPlaying = self.isTransportPlaying
            let activeLoopRange = loopEnabled ? loopRange : nil
            var scratchController = self.scratchController
            let scratchIntent = pendingScratchIntent
            pendingScratchIntent = nil
            let scratchTargetOffset = self.scratchTargetOffset
            let pendingScratchAdoption = self.pendingScratchAdoption
            self.pendingScratchAdoption = false
            lock.unlock()

            guard
                let trackData,
                trackData.frameCount > 0,
                trackData.sampleRate > 0
            else {
                lock.lock()
                self.scratchController = scratchController
                lastRenderedRate = 1
                lastScratchAudible = false
                lock.unlock()
                return noErr
            }

            let bufferDuration = Double(frameCount) / trackData.sampleRate
            var effectiveRate = basePlaybackRate

            scratchController.configureRenderCadence(
                frameCount: Int(frameCount),
                sampleRate: trackData.sampleRate
            )

            if let scratchIntent {
                switch scratchIntent {
                case .begin(let wasPlaying):
                    scratchController.begin(
                        wasPlaying: wasPlaying,
                        playbackRateWhenPlaying: basePlaybackRate
                    )
                case .end:
                    if scratchController.isScratching {
                        scratchController.end()
                    }
                }
            }

            if pendingScratchAdoption {
                let adoptionRate = scratchController.isScratchAudible
                    ? scratchController.currentRate
                    : basePlaybackRate
                scratchController.adoptTransportPosition(preservingRate: adoptionRate)
            }

            if scratchController.isScratching {
                effectiveRate = scratchController.process(
                    scratchTargetOffset: scratchTargetOffset,
                    dt: bufferDuration
                )
            } else if scratchController.isReleasing {
                effectiveRate = scratchController.releaseRate(dt: bufferDuration)
            }

            let scratchAudible = scratchController.isScratchAudible
            let renderRate = resolvedRenderRate(
                effectiveRate: effectiveRate,
                basePlaybackRate: basePlaybackRate,
                isTransportPlaying: isTransportPlaying,
                isScratchAudible: scratchAudible
            )

            guard (isTransportPlaying || scratchAudible), renderRate.isFinite else {
                lock.lock()
                self.scratchController = scratchController
                lastRenderedRate = renderRate
                lastScratchAudible = scratchAudible
                lock.unlock()
                return noErr
            }

            var writableChannels: [UnsafeMutableBufferPointer<Float>] = []
            writableChannels.reserveCapacity(outputBufferList.count)

            for index in outputBufferList.indices {
                guard let mData = outputBufferList[index].mData else {
                    writableChannels.append(.init(start: nil, count: 0))
                    continue
                }

                let pointer = mData.assumingMemoryBound(to: Float.self)
                writableChannels.append(
                    UnsafeMutableBufferPointer(
                        start: pointer,
                        count: Int(frameCount)
                    )
                )
            }

            let framesToRender = Int(frameCount)
            let maxRenderableFrame = Double(max(0, trackData.frameCount - 1))
            var didLoopWrapWhileScratching = false

            for renderedFrame in 0..<framesToRender {
                let readFrame = normalizedFrame(
                    playhead,
                    frameCount: trackData.frameCount,
                    loopRange: activeLoopRange
                )

                for outputChannelIndex in writableChannels.indices {
                    guard renderedFrame < writableChannels[outputChannelIndex].count else { continue }

                    let sourceChannel = min(outputChannelIndex, trackData.channelCount - 1)
                    let sample = interpolatedSample(
                        at: readFrame,
                        from: trackData.channelSamples[sourceChannel]
                    )

                    writableChannels[outputChannelIndex][renderedFrame] = sample
                }

                if let activeLoopRange {
                    let nextPlayhead = readFrame + renderRate
                    let wrappedPlayhead = wrappedFrame(nextPlayhead, within: activeLoopRange)
                    if scratchAudible,
                       abs(wrappedPlayhead - nextPlayhead) > 0.000_1 {
                        didLoopWrapWhileScratching = true
                    }
                    playhead = wrappedPlayhead
                } else {
                    let nextPlayhead = readFrame + renderRate
                    playhead = max(0, min(maxRenderableFrame, nextPlayhead))
                }
            }

            if didLoopWrapWhileScratching {
                scratchController.adoptTransportPosition(preservingRate: renderRate)
            }

            lock.lock()
            playheadFrame = playhead
            self.scratchController = scratchController
            lastRenderedRate = renderRate
            lastScratchAudible = scratchAudible

            if activeLoopRange == nil,
               renderRate >= 0,
               playhead >= maxRenderableFrame {
                self.isTransportPlaying = false
            }
            lock.unlock()

            return noErr
        }

        private func resolvedRenderRate(
            effectiveRate: Double,
            basePlaybackRate: Double,
            isTransportPlaying: Bool,
            isScratchAudible: Bool
        ) -> Double {
            if isScratchAudible {
                return max(-4, min(4, effectiveRate.isFinite ? effectiveRate : 0))
            }

            if isTransportPlaying {
                return max(-4, min(4, basePlaybackRate.isFinite ? basePlaybackRate : 1))
            }

            return 1
        }

        private func normalizedFrame(
            _ frame: Double,
            frameCount: Int,
            loopRange: LoopFrameRange?
        ) -> Double {
            guard frameCount > 0 else { return 0 }

            if let loopRange {
                return wrappedFrame(frame, within: loopRange)
            }

            let maxFrame = Double(max(0, frameCount - 1))
            return max(0, min(maxFrame, frame))
        }

        private func wrappedFrame(_ frame: Double, within range: LoopFrameRange) -> Double {
            let duration = range.duration
            guard duration > 0 else { return range.startFrame }

            var offset = (frame - range.startFrame).truncatingRemainder(dividingBy: duration)
            if offset < 0 {
                offset += duration
            }

            return range.startFrame + offset
        }

        private func interpolatedSample(
            at frame: Double,
            from channelSamples: [Float]
        ) -> Float {
            guard !channelSamples.isEmpty else { return 0 }

            let lowerIndex = max(0, min(channelSamples.count - 1, Int(frame.rounded(.down))))
            let upperIndex = max(0, min(channelSamples.count - 1, lowerIndex + 1))

            let fraction = Float(frame - Double(lowerIndex))
            let lower = channelSamples[lowerIndex]
            let upper = channelSamples[upperIndex]

            return lower + ((upper - lower) * fraction)
        }
    }

    private final class DeckAudioChain {
        let sourceNode: AVAudioSourceNode
        let equalizer = AVAudioUnitEQ(numberOfBands: 3)
        let levelMixer = AVAudioMixerNode()
        let renderState: DeckRenderState

        init(renderFormat: AVAudioFormat) {
            let renderState = DeckRenderState()
            self.renderState = renderState

            sourceNode = AVAudioSourceNode(format: renderFormat) { _, _, frameCount, audioBufferList -> OSStatus in
                renderState.render(
                    frameCount: frameCount,
                    audioBufferList: audioBufferList
                )
            }

            configureEqualizerBands()
        }

        private func configureEqualizerBands() {
            guard equalizer.bands.count == 3 else { return }

            equalizer.bands[0].filterType = .parametric
            equalizer.bands[0].frequency = 120
            equalizer.bands[0].bandwidth = 1.0
            equalizer.bands[0].gain = 0
            equalizer.bands[0].bypass = false

            equalizer.bands[1].filterType = .parametric
            equalizer.bands[1].frequency = 1_000
            equalizer.bands[1].bandwidth = 1.0
            equalizer.bands[1].gain = 0
            equalizer.bands[1].bypass = false

            equalizer.bands[2].filterType = .parametric
            equalizer.bands[2].frequency = 8_000
            equalizer.bands[2].bandwidth = 1.0
            equalizer.bands[2].gain = 0
            equalizer.bands[2].bypass = false
        }
    }

    private let avAudioEngine = AVAudioEngine()
    private let renderFormat: AVAudioFormat
    private let stateStore: AudioEngineStateStore
    private let stateBroadcaster = AsyncStreamBroadcaster<AudioEngineSnapshot>()
    private let tickBroadcaster = AsyncStreamBroadcaster<AudioEngineTransportTick>()
    private let tickInterval: Duration
    private let scratchTickInterval: Duration
    private let dateProvider: @Sendable () -> Date

    private var deckChains: [DeckID: DeckAudioChain] = [:]
    private var tickTask: Task<Void, Never>?

    var state: AudioEngineSnapshot {
        stateStore.snapshot
    }

    init(
        seedSnapshot: AudioEngineSnapshot = .empty,
        tickInterval: Duration = .milliseconds(100),
        scratchTickInterval: Duration = .milliseconds(16),
        dateProvider: @escaping @Sendable () -> Date = Date.init
    ) {
        let mixerFormat = avAudioEngine.mainMixerNode.outputFormat(forBus: 0)
        self.renderFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: mixerFormat.sampleRate,
            channels: 2,
            interleaved: false
        ) ?? mixerFormat

        self.stateStore = AudioEngineStateStore(
            seedDeckStates: seedSnapshot.deckStates,
            mixerState: seedSnapshot.mixerState
        )
        self.tickInterval = tickInterval
        self.scratchTickInterval = scratchTickInterval
        self.dateProvider = dateProvider

        setupAudioGraph()
        applyMixerToAudioGraph()
        startClock()
    }

    isolated deinit {
        tickTask?.cancel()
        stateBroadcaster.finish()
        tickBroadcaster.finish()
    }

    func stateUpdates() -> AsyncStream<AudioEngineSnapshot> {
        stateBroadcaster.makeStream(initialValue: state)
    }

    func transportTicks() -> AsyncStream<AudioEngineTransportTick> {
        tickBroadcaster.makeStream(initialValue: makeTick(date: dateProvider()))
    }

    func liveState() -> AudioEngineSnapshot {
        _ = stateStore.advanceClock(now: dateProvider())
        return stateStore.snapshot
    }

    func load(track: Track, on deckID: DeckID) async throws {
        let fileURL = try resolveURL(for: track)

        let trackData: TrackPCMData
        do {
            trackData = try decodeTrack(at: fileURL)
        } catch {
            throw AudioEngineError.audioPipelineFailure(
                "Failed decoding track \(track.title): \(error.localizedDescription)"
            )
        }

        deckChains[deckID]?.renderState.configureTrack(trackData)
        stateStore.load(track: track, on: deckID)
        syncRendererState(for: deckID, includePlayhead: true)
        applyMixerToAudioGraph()
        emitState()
    }

    func unload(deck deckID: DeckID) async {
        deckChains[deckID]?.renderState.clear()
        stateStore.unload(deck: deckID)
        syncRendererState(for: deckID, includePlayhead: true)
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
        try ensureAudioEngineRunning()
        syncRendererState(for: deckID, includePlayhead: true)
        emitState()
    }

    func pause(deck deckID: DeckID) async {
        stateStore.pause(deck: deckID, now: dateProvider())
        syncRendererState(for: deckID, includePlayhead: true)
        emitState()
    }

    func cue(deck deckID: DeckID) async {
        stateStore.cue(deck: deckID, now: dateProvider())
        syncRendererState(for: deckID, includePlayhead: true)
        emitState()
    }

    func seek(deck deckID: DeckID, to time: TimeInterval) async throws -> AudioEngineTransportCommandResult {
        let result = try stateStore.seek(deck: deckID, to: time, now: dateProvider())
        syncRendererState(for: deckID, includePlayhead: true)
        emitState()
        return result
    }

    func jump(deck deckID: DeckID, by jump: DeckTransportJump) async throws -> AudioEngineTransportCommandResult {
        let result = try stateStore.jump(deck: deckID, by: jump, now: dateProvider())
        syncRendererState(for: deckID, includePlayhead: true)
        emitState()
        return result
    }

    func setLoopRange(_ range: LoopRange, on deckID: DeckID) async throws -> AudioEngineTransportCommandResult {
        let result = try stateStore.setLoopRange(range, on: deckID, now: dateProvider())
        syncRendererState(for: deckID, includePlayhead: true)
        emitState()
        return result
    }

    func setLoopEnabled(_ isEnabled: Bool, on deckID: DeckID) async throws -> AudioEngineTransportCommandResult {
        let result = try stateStore.setLoopEnabled(isEnabled, on: deckID, now: dateProvider())
        syncRendererState(for: deckID, includePlayhead: true)
        emitState()
        return result
    }

    func clearLoop(on deckID: DeckID) async throws -> AudioEngineTransportCommandResult {
        let result = try stateStore.clearLoop(on: deckID, now: dateProvider())
        syncRendererState(for: deckID, includePlayhead: true)
        emitState()
        return result
    }

    func setScratching(_ isScratching: Bool, on deckID: DeckID) async {
        let now = dateProvider()
        let wasPlaying = state.deckState(for: deckID)?.transport.playbackStatus == .playing

        if isScratching {
            try? ensureAudioEngineRunning()
        }

        stateStore.setScratching(
            isScratching,
            on: deckID,
            now: now
        )
        deckChains[deckID]?.renderState.setScratching(
            isScratching,
            wasPlaying: wasPlaying
        )
        syncRendererState(for: deckID, includePlayhead: isScratching)
        emitState()
    }

    func setScratchTarget(_ targetOffsetSeconds: Double, on deckID: DeckID) async {
        let now = dateProvider()
        let target = ScratchTargetContract.sanitize(targetOffsetSeconds)
        stateStore.setScratchTarget(target, on: deckID, now: now)
        deckChains[deckID]?.renderState.setScratchTarget(target)
    }

    @available(*, deprecated, message: "Use setScratchTarget(_:on:).")
    func setScratchDelta(_ delta: Double, on deckID: DeckID) async {
        let normalizedDelta = ScratchTargetContract.sanitize(delta)
        stateStore.setScratchDelta(
            normalizedDelta,
            on: deckID,
            now: dateProvider()
        )
        deckChains[deckID]?.renderState.addScratchDelta(normalizedDelta)
    }

    func setCrossfader(_ value: Double) async {
        stateStore.setCrossfader(value)
        applyMixerToAudioGraph()
        emitState()
    }

    func setTempoAdjustment(_ value: Double, on deckID: DeckID) async {
        stateStore.setTempoAdjustment(value, on: deckID, now: dateProvider())
        syncRendererState(for: deckID, includePlayhead: false)
        emitState()
    }

    func setChannelLevel(_ value: Double, on deckID: DeckID) async {
        stateStore.setChannelLevel(value, on: deckID)
        applyMixerToAudioGraph()
        emitState()
    }

    func setEQ(_ value: Double, band: MixerEQBand, on deckID: DeckID) async {
        stateStore.setEQ(value, band: band, on: deckID)
        applyMixerToAudioGraph()
        emitState()
    }

    private func setupAudioGraph() {
#if os(iOS)
        configureAudioSession()
#endif

        for deckID in DeckID.allCases {
            let chain = DeckAudioChain(renderFormat: renderFormat)
            deckChains[deckID] = chain

            avAudioEngine.attach(chain.sourceNode)
            avAudioEngine.attach(chain.equalizer)
            avAudioEngine.attach(chain.levelMixer)

            avAudioEngine.connect(chain.sourceNode, to: chain.equalizer, format: renderFormat)
            avAudioEngine.connect(chain.equalizer, to: chain.levelMixer, format: renderFormat)
            avAudioEngine.connect(chain.levelMixer, to: avAudioEngine.mainMixerNode, format: renderFormat)
        }
    }

#if os(iOS)
    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()

        do {
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
        } catch {
            // Audio session setup failure should not block preview/debug paths.
        }
    }
#endif

    private func ensureAudioEngineRunning() throws {
        guard !avAudioEngine.isRunning else { return }

        do {
            try avAudioEngine.start()
        } catch {
            throw AudioEngineError.audioPipelineFailure(
                "Failed starting audio engine: \(error.localizedDescription)"
            )
        }
    }

    private func applyMixerToAudioGraph() {
        let mixer = state.mixerState

        for deckID in DeckID.allCases {
            guard
                let chain = deckChains[deckID],
                let deckState = state.deckState(for: deckID)
            else {
                continue
            }

            let channelState = mixer.channelState(for: deckID)
            let crossfadeGain = crossfadeGainForDeck(deckID, crossfader: mixer.crossfader)
            let muteMultiplier: Double = channelState.isMuted ? 0 : 1
            let outputGain = max(0, min(1, crossfadeGain * channelState.level * muteMultiplier))

            chain.levelMixer.outputVolume = Float(outputGain)
            applyEqualizer(channelState: channelState, to: chain.equalizer)

            chain.renderState.setTransportPlaying(
                deckState.transport.playbackStatus == .playing
            )
        }
    }

    private func applyEqualizer(channelState: MixerChannelState, to equalizer: AVAudioUnitEQ) {
        guard equalizer.bands.count == 3 else { return }

        equalizer.bands[0].gain = Float(dbGain(fromNormalizedValue: channelState.lowEQ))
        equalizer.bands[1].gain = Float(dbGain(fromNormalizedValue: channelState.midEQ))
        equalizer.bands[2].gain = Float(dbGain(fromNormalizedValue: channelState.highEQ))
    }

    private func dbGain(fromNormalizedValue value: Double) -> Double {
        (max(0, min(1, value)) - 0.5) * 48
    }

    private func crossfadeGainForDeck(_ deckID: DeckID, crossfader: Double) -> Double {
        MixerState.crossfaderContribution(for: deckID, crossfader: crossfader)
    }

    private func resolveURL(for track: Track) throws -> URL {
        switch track.source.kind {
        case .bundledSample:
            let reference = track.source.reference
            let fileURL = URL(fileURLWithPath: reference)
            let resourceName = fileURL.deletingPathExtension().lastPathComponent
            let fileExtension = fileURL.pathExtension

            if let url = Bundle.main.url(
                forResource: resourceName,
                withExtension: fileExtension.isEmpty ? nil : fileExtension
            ) {
                return url
            }

            throw AudioEngineError.trackAssetNotFound(track)

        case .localLibrary:
            let url = URL(fileURLWithPath: track.source.reference)
            guard FileManager.default.fileExists(atPath: url.path) else {
                throw AudioEngineError.trackAssetNotFound(track)
            }
            return url
        }
    }

    private func decodeTrack(at fileURL: URL) throws -> TrackPCMData {
        let sourceFile = try AVAudioFile(forReading: fileURL)

        guard let converter = AVAudioConverter(from: sourceFile.processingFormat, to: renderFormat) else {
            throw AudioEngineError.audioPipelineFailure("Unsupported audio format conversion.")
        }

        let sourceFrameCapacity: AVAudioFrameCount = 4_096
        let convertedFrameCapacity: AVAudioFrameCount = 4_096

        guard let sourceBuffer = AVAudioPCMBuffer(
            pcmFormat: sourceFile.processingFormat,
            frameCapacity: sourceFrameCapacity
        ) else {
            throw AudioEngineError.audioPipelineFailure("Could not allocate source decode buffer.")
        }

        guard let convertedBuffer = AVAudioPCMBuffer(
            pcmFormat: renderFormat,
            frameCapacity: convertedFrameCapacity
        ) else {
            throw AudioEngineError.audioPipelineFailure("Could not allocate converted decode buffer.")
        }

        final class DecodeInputState: @unchecked Sendable {
            let sourceFile: AVAudioFile
            let sourceBuffer: AVAudioPCMBuffer
            let sourceFrameCapacity: AVAudioFrameCount
            var sourceFinished = false

            init(
                sourceFile: AVAudioFile,
                sourceBuffer: AVAudioPCMBuffer,
                sourceFrameCapacity: AVAudioFrameCount
            ) {
                self.sourceFile = sourceFile
                self.sourceBuffer = sourceBuffer
                self.sourceFrameCapacity = sourceFrameCapacity
            }
        }

        let decodeInputState = DecodeInputState(
            sourceFile: sourceFile,
            sourceBuffer: sourceBuffer,
            sourceFrameCapacity: sourceFrameCapacity
        )

        var convertedSamples = Array(
            repeating: [Float](),
            count: Int(renderFormat.channelCount)
        )

        let inputBlock: AVAudioConverterInputBlock = { _, status in
            if decodeInputState.sourceFinished {
                status.pointee = .endOfStream
                return nil
            }

            decodeInputState.sourceBuffer.frameLength = 0

            do {
                try decodeInputState.sourceFile.read(
                    into: decodeInputState.sourceBuffer,
                    frameCount: decodeInputState.sourceFrameCapacity
                )
            } catch {
                decodeInputState.sourceFinished = true
                status.pointee = .endOfStream
                return nil
            }

            if decodeInputState.sourceBuffer.frameLength == 0 {
                decodeInputState.sourceFinished = true
                status.pointee = .endOfStream
                return nil
            }

            status.pointee = .haveData
            return decodeInputState.sourceBuffer
        }

        var decodeCompleted = false

        while !decodeCompleted {
            convertedBuffer.frameLength = 0
            var conversionError: NSError?

            let conversionStatus = converter.convert(
                to: convertedBuffer,
                error: &conversionError,
                withInputFrom: inputBlock
            )

            if let conversionError {
                throw AudioEngineError.audioPipelineFailure(
                    "Audio conversion failed: \(conversionError.localizedDescription)"
                )
            }

            let frameLength = Int(convertedBuffer.frameLength)
            if frameLength > 0,
               let floatChannelData = convertedBuffer.floatChannelData {
                for channelIndex in convertedSamples.indices {
                    let channelPointer = floatChannelData[channelIndex]
                    let samples = UnsafeBufferPointer(
                        start: channelPointer,
                        count: frameLength
                    )
                    convertedSamples[channelIndex].append(contentsOf: samples)
                }
            }

            switch conversionStatus {
            case .haveData, .inputRanDry:
                continue
            case .endOfStream:
                decodeCompleted = true
            case .error:
                throw AudioEngineError.audioPipelineFailure("Audio conversion failed with an unknown status.")
            @unknown default:
                decodeCompleted = true
            }
        }

        let decodedFrameCount = convertedSamples.first?.count ?? 0
        guard decodedFrameCount > 0 else {
            throw AudioEngineError.audioPipelineFailure("Decoded output contained no audio frames.")
        }

        return TrackPCMData(
            channelSamples: convertedSamples,
            sampleRate: renderFormat.sampleRate
        )
    }

    private func startClock() {
        tickTask?.cancel()

        tickTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let interval = self.isScratchSyncActive() ? self.scratchTickInterval : self.tickInterval
                try? await Task.sleep(for: interval)
                self.handleTick()
            }
        }
    }

    private func isScratchSyncActive() -> Bool {
        for deckID in DeckID.allCases {
            if let deckState = state.deckState(for: deckID),
               deckState.transport.isScratching {
                return true
            }

            if let renderSnapshot = deckChains[deckID]?.renderState.transportSnapshot(),
               renderSnapshot.isScratchAudible {
                return true
            }
        }

        return false
    }

    private func handleTick() {
        let now = dateProvider()
        let didAdvance = stateStore.advanceClock(now: now)

        syncRendererStateForAllDecks(includePlayhead: false)

        var didSyncRenderedTransport = false
        for deckID in DeckID.allCases {
            guard
                let deckState = state.deckState(for: deckID),
                let renderSnapshot = deckChains[deckID]?.renderState.transportSnapshot()
            else {
                continue
            }

            let syncThreshold: Double
            if renderSnapshot.isScratchAudible || deckState.transport.isScratching {
                syncThreshold = 0.001
            } else {
                syncThreshold = 0.01
            }

            let shouldSync = abs(renderSnapshot.currentTime - deckState.transport.currentTime) >= syncThreshold
                || abs(renderSnapshot.playbackRate - deckState.transport.playbackRate) >= syncThreshold
                || renderSnapshot.isScratchAudible != deckState.transport.isScratching

            guard shouldSync else { continue }

            stateStore.syncRenderedTransport(
                currentTime: renderSnapshot.currentTime,
                playbackRate: renderSnapshot.playbackRate,
                isScratchAudible: renderSnapshot.isScratchAudible,
                on: deckID,
                now: now
            )
            didSyncRenderedTransport = true
        }

        if didAdvance || didSyncRenderedTransport {
            stateBroadcaster.yield(state)
        }

        tickBroadcaster.yield(makeTick(date: now))
    }

    private func syncRendererStateForAllDecks(includePlayhead: Bool) {
        for deckID in DeckID.allCases {
            syncRendererState(for: deckID, includePlayhead: includePlayhead)
        }
    }

    private func syncRendererState(
        for deckID: DeckID,
        includePlayhead: Bool
    ) {
        guard
            let chain = deckChains[deckID],
            let deckState = state.deckState(for: deckID)
        else {
            return
        }

        if deckState.transport.isScratching {
            chain.renderState.setPlaybackRate(deckState.transport.steadyPlaybackRate)
        } else {
            chain.renderState.setPlaybackRate(deckState.transport.playbackRate)
        }
        chain.renderState.setLoop(
            range: deckState.transport.loopState.range,
            isEnabled: deckState.transport.loopState.isEnabled
        )
        chain.renderState.setTransportPlaying(
            deckState.transport.playbackStatus == .playing
        )

        if includePlayhead {
            chain.renderState.setPlayhead(time: deckState.transport.currentTime)
        }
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
