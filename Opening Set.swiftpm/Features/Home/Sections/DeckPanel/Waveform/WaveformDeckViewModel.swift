import CoreGraphics
import Foundation
import Observation

struct WaveformDisplayWindow: Equatable, Sendable {
    var startTime: TimeInterval
    var duration: TimeInterval

    var endTime: TimeInterval {
        startTime + duration
    }
}

@MainActor
@Observable
final class WaveformDeckViewModel {
    let deckID: DeckID

    private let waveformDataAnalyzer: any WaveformDataAnalyzing
    private let seekAction: @MainActor (TimeInterval) async -> Void
    private var beginWaveformScratchAction: @MainActor () -> Void
    private var updateWaveformScratchAction: @MainActor (ScratchTargetContractValue) -> Void
    private var endWaveformScratchAction: @MainActor () -> Void
    private let nowProvider: () -> Date
    private let jumpThrottleInterval: TimeInterval
    private let minimumJumpDelta: TimeInterval
    private let maximumTransportProjectionAge: TimeInterval

    private(set) var renderSource: WaveformMetalRenderSource?
    private(set) var trackDuration: TimeInterval = 0
    private(set) var playbackStatus: DeckPlaybackStatus = .stopped
    private(set) var transportAnchorTime: TimeInterval = 0
    private(set) var transportAnchorDate: Date = .distantPast
    private(set) var transportAnchorRate: Double = 1
    private(set) var isScratchActive: Bool = false
    private(set) var cuePoint: TimeInterval?
    private(set) var loopState: LoopState = .inactive
    private(set) var analysis: TrackTimingAnalysis?
    private(set) var isOverviewInteracting: Bool = false
    private(set) var overviewInteractionTime: TimeInterval?
    private(set) var isWaveformScratchInteracting: Bool = false
    private(set) var isWaveformLoading: Bool = false
    private(set) var waveformLoadProgress: Double = 0
    private(set) var waveformLoadError: String?
    private(set) var isWaveformVisible: Bool = false

    private var loadedTrack: Track?
    private var waveformWindowState: DeckWaveformWindowState?
    private var loadTask: Task<Void, Never>?
    private var lastJumpDispatchDate: Date = .distantPast
    private var lastJumpDispatchedTime: TimeInterval?
    private var lastWaveformScratchTargetOffset: Double = 0
    private var projectedBeatMarkersCache: [BeatGridMarker] = []
    private var steadyPlaybackRate: Double = 1

    init(
        deckID: DeckID,
        waveformDataAnalyzer: any WaveformDataAnalyzing,
        seekAction: @escaping @MainActor (TimeInterval) async -> Void,
        beginWaveformScratchAction: @escaping @MainActor () -> Void = {},
        updateWaveformScratchAction: @escaping @MainActor (ScratchTargetContractValue) -> Void = { _ in },
        endWaveformScratchAction: @escaping @MainActor () -> Void = {},
        nowProvider: @escaping () -> Date = Date.init,
        jumpThrottleInterval: TimeInterval = 0.085,
        minimumJumpDelta: TimeInterval = 0.04,
        maximumTransportProjectionAge: TimeInterval = 0.4
    ) {
        self.deckID = deckID
        self.waveformDataAnalyzer = waveformDataAnalyzer
        self.seekAction = seekAction
        self.beginWaveformScratchAction = beginWaveformScratchAction
        self.updateWaveformScratchAction = updateWaveformScratchAction
        self.endWaveformScratchAction = endWaveformScratchAction
        self.nowProvider = nowProvider
        self.jumpThrottleInterval = max(0, jumpThrottleInterval)
        self.minimumJumpDelta = max(0, minimumJumpDelta)
        self.maximumTransportProjectionAge = max(0.05, maximumTransportProjectionAge)
    }

    var hasTrack: Bool {
        loadedTrack != nil
    }

    var shouldAnimate: Bool {
        isWaveformVisible && (
            playbackStatus == .playing
                || isScratchActive
                || isOverviewInteracting
                || isWaveformScratchInteracting
        )
    }

    func setWaveformVisibility(_ isVisible: Bool) {
        guard isWaveformVisible != isVisible else {
            return
        }

        isWaveformVisible = isVisible
    }

    func update(
        deckState: DeckState,
        trackLoadState: DeckTrackLoadState,
        trackAnalysisState: DeckTrackAnalysisState,
        waveformWindowState: DeckWaveformWindowState?
    ) {
        let now = nowProvider()

        if self.waveformWindowState != waveformWindowState {
            self.waveformWindowState = waveformWindowState
        }

        syncTrack(deckState.loadedTrack)
        syncTransport(deckState.transport, at: now)
        syncMarkers(trackAnalysisState.resolvedAnalysis)

        if cuePoint != deckState.transport.cuePoint {
            cuePoint = deckState.transport.cuePoint
        }

        if loopState != deckState.transport.loopState {
            loopState = deckState.transport.loopState
        }

        if case .failed(let message) = trackLoadState,
           loadedTrack != nil,
           renderSource == nil,
           waveformLoadError != message {
            waveformLoadError = message
        }
    }

    func focusTime(at date: Date) -> TimeInterval {
        if let interactionTime = overviewInteractionTime {
            return interactionTime
        }

        return currentPlaybackTime(at: date)
    }

    func overviewWindow() -> WaveformDisplayWindow {
        WaveformDisplayWindow(
            startTime: 0,
            duration: max(0.001, trackDuration)
        )
    }

    func zoomWindow(for focusTime: TimeInterval) -> WaveformDisplayWindow {
        let duration = resolvedZoomDuration()
        return WaveformDisplayWindow(
            startTime: focusTime - (duration * 0.5),
            duration: duration
        )
    }

    func overviewSelectionWindow(for focusTime: TimeInterval) -> WaveformDisplayWindow {
        let zoom = zoomWindow(for: focusTime)
        let clampedStart = max(0, zoom.startTime)
        let clampedEnd = min(trackDuration, zoom.endTime)

        guard clampedEnd > clampedStart else {
            return WaveformDisplayWindow(startTime: clampedStart, duration: 0)
        }

        return WaveformDisplayWindow(
            startTime: clampedStart,
            duration: clampedEnd - clampedStart
        )
    }

    func visibleBeatMarkers(
        in window: WaveformDisplayWindow,
        includeNeighboringBeats: Bool = true
    ) -> [BeatGridMarker] {
        guard !projectedBeatMarkersCache.isEmpty else {
            return []
        }

        return markerSlice(
            in: window,
            markers: projectedBeatMarkersCache,
            includeNeighboringBeats: includeNeighboringBeats
        )
    }

    func overviewBeatMarkers() -> [BeatGridMarker] {
        []
    }

    func overviewTime(forX locationX: CGFloat, width: CGFloat) -> TimeInterval {
        guard width > 0 else {
            return 0
        }

        let normalized = min(max(0, Double(locationX / width)), 1)
        return normalized * max(0, trackDuration)
    }

    func updateOverviewInteraction(to requestedTime: TimeInterval, isFinal: Bool) {
        guard hasTrack else {
            return
        }

        let clampedTime = clampedTrackTime(requestedTime)

        if !isOverviewInteracting {
            isOverviewInteracting = true
        }

        if overviewInteractionTime != clampedTime {
            overviewInteractionTime = clampedTime
        }

        dispatchSeekIfNeeded(to: clampedTime, force: isFinal)

        if isFinal {
            isOverviewInteracting = false
            overviewInteractionTime = nil
        }
    }

    func configureWaveformScratchActions(
        onBegin: @escaping @MainActor () -> Void,
        onUpdate: @escaping @MainActor (ScratchTargetContractValue) -> Void,
        onEnd: @escaping @MainActor () -> Void
    ) {
        beginWaveformScratchAction = onBegin
        updateWaveformScratchAction = onUpdate
        endWaveformScratchAction = onEnd
    }

    func beginWaveformScratch() {
        guard hasTrack else {
            return
        }

        guard !isWaveformScratchInteracting else {
            return
        }

        isWaveformScratchInteracting = true
        lastWaveformScratchTargetOffset = 0
        beginWaveformScratchAction()
    }

    func updateWaveformScratch(
        dragDisplacementX: CGFloat,
        viewWidth: CGFloat,
        zoomWindowDuration: TimeInterval
    ) {
        guard hasTrack else {
            return
        }

        guard isWaveformScratchInteracting else {
            return
        }

        let projectedOffset = WaveformScratchProjection.targetOffsetSeconds(
            dragDisplacementX: dragDisplacementX,
            viewWidth: viewWidth,
            zoomWindowDuration: zoomWindowDuration
        )
        guard ScratchTargetContract.hasSignificantChange(
            from: lastWaveformScratchTargetOffset,
            to: projectedOffset
        ) else {
            return
        }

        lastWaveformScratchTargetOffset = projectedOffset
        updateWaveformScratchAction(
            ScratchTargetContractValue(offsetSeconds: projectedOffset)
        )
    }

    func endWaveformScratch() {
        guard isWaveformScratchInteracting else {
            return
        }

        isWaveformScratchInteracting = false
        lastWaveformScratchTargetOffset = 0
        endWaveformScratchAction()
    }

    private func currentPlaybackTime(at date: Date) -> TimeInterval {
        var currentTime = transportAnchorTime

        if playbackStatus == .playing || isScratchActive {
            let elapsed = max(0, date.timeIntervalSince(transportAnchorDate))
            let projectedElapsed = min(elapsed, maximumTransportProjectionAge)
            currentTime += projectedElapsed * transportAnchorRate
            currentTime = loopWrappedTime(
                projectedTime: currentTime,
                anchorTime: transportAnchorTime,
                playbackRate: transportAnchorRate
            )
        }

        return clampedTrackTime(currentTime)
    }

    private func resolvedZoomDuration() -> TimeInterval {
        if let configuredDuration = waveformWindowState?.playingZoom.duration,
           configuredDuration.isFinite,
           configuredDuration > 0 {
            return WaveformDefaults.clampedPlayingZoomDuration(configuredDuration)
        }

        return WaveformDefaults.resolvedPlayingZoomDuration(
            forSteadyPlaybackRate: steadyPlaybackRate
        )
    }

    private func syncTrack(_ nextTrack: Track?) {
        if loadedTrack?.id == nextTrack?.id {
            if let nextTrack,
               trackDuration != nextTrack.duration {
                trackDuration = max(0, nextTrack.duration)
                rebuildMarkerCaches()
            }
            return
        }

        loadTask?.cancel()
        loadedTrack = nextTrack
        renderSource = nil
        waveformLoadError = nil
        isWaveformLoading = false
        waveformLoadProgress = 0

        guard let nextTrack else {
            endWaveformScratch()
            trackDuration = 0
            analysis = nil
            clearMarkerCaches()
            return
        }

        trackDuration = max(0, nextTrack.duration)
        isWaveformLoading = true
        waveformLoadProgress = 0

        loadTask = Task(priority: .utility) { [waveformDataAnalyzer] in
            do {
                let stream = await waveformDataAnalyzer.progressivePyramid(for: nextTrack)

                for try await snapshot in stream {
                    let renderSource = WaveformMetalRenderSource(
                        pyramid: snapshot.pyramid,
                        completedSampleCount: snapshot.completedSampleCount,
                        isFinal: snapshot.isFinal
                    )

                    await MainActor.run { [weak self] in
                        guard let self,
                              self.loadedTrack?.id == nextTrack.id
                        else {
                            return
                        }

                        self.renderSource = renderSource
                        self.waveformLoadProgress = snapshot.completionFraction
                        self.isWaveformLoading = !snapshot.isFinal
                        self.waveformLoadError = nil
                        if self.trackDuration <= 0 {
                            self.trackDuration = max(0, snapshot.pyramid.duration)
                        }
                    }
                }
            } catch {
                await MainActor.run { [weak self] in
                    guard let self,
                          self.loadedTrack?.id == nextTrack.id
                    else {
                        return
                    }

                    self.isWaveformLoading = false
                    self.waveformLoadProgress = 0
                    self.waveformLoadError = self.localizedMessage(for: error)
                }
            }
        }
    }

    private func syncTransport(_ transport: DeckTransportState, at now: Date) {
        if playbackStatus != transport.playbackStatus {
            playbackStatus = transport.playbackStatus
        }

        if isScratchActive != transport.isScratching {
            isScratchActive = transport.isScratching
        }

        let nextSteadyPlaybackRate = transport.steadyPlaybackRate
        if steadyPlaybackRate != nextSteadyPlaybackRate {
            steadyPlaybackRate = nextSteadyPlaybackRate
        }

        guard !isOverviewInteracting else {
            return
        }

        let projectedRate = resolvedTransportProjectionRate(transport)
        if transportAnchorTime != transport.currentTime
            || transportAnchorRate != projectedRate
            || transportAnchorDate != now {
            transportAnchorTime = transport.currentTime
            transportAnchorDate = now
            transportAnchorRate = projectedRate
        }
    }

    private func resolvedTransportProjectionRate(_ transport: DeckTransportState) -> Double {
        let fallbackRate: Double = transport.playbackStatus == .playing ? 1 : 0
        guard transport.playbackRate.isFinite else {
            return fallbackRate
        }

        if transport.isScratching {
            return max(-4, min(4, transport.playbackRate))
        }

        guard transport.playbackStatus == .playing else {
            return 0
        }

        return max(-4, min(4, transport.playbackRate))
    }

    private func loopWrappedTime(
        projectedTime: TimeInterval,
        anchorTime: TimeInterval,
        playbackRate: Double
    ) -> TimeInterval {
        guard
            loopState.isEnabled,
            let loopRange = loopState.range
        else {
            return projectedTime
        }

        let loopStart = loopRange.startTime
        let loopEnd = loopRange.endTime
        let loopDuration = loopRange.duration

        guard loopDuration > 0 else {
            return projectedTime
        }

        // Apply loop boundary interpolation: only wrap when the
        // anchor position starts inside the loop and projected motion crosses
        // the active loop boundary.
        if playbackRate > 0,
           projectedTime > loopEnd,
           anchorTime >= loopStart,
           anchorTime <= loopEnd {
            let overflow = projectedTime - loopEnd
            return loopStart + overflow.truncatingRemainder(dividingBy: loopDuration)
        }

        if playbackRate < 0,
           projectedTime < loopStart,
           anchorTime >= loopStart,
           anchorTime <= loopEnd {
            let overflow = loopStart - projectedTime
            return loopEnd - overflow.truncatingRemainder(dividingBy: loopDuration)
        }

        return projectedTime
    }

    private func syncMarkers(_ nextAnalysis: TrackTimingAnalysis?) {
        if analysis != nextAnalysis {
            analysis = nextAnalysis
            rebuildMarkerCaches()
        }
    }

    private func dispatchSeekIfNeeded(to targetTime: TimeInterval, force: Bool) {
        let now = nowProvider()

        if !force {
            let elapsedSinceLastDispatch = now.timeIntervalSince(lastJumpDispatchDate)
            if elapsedSinceLastDispatch < jumpThrottleInterval {
                return
            }

            if let lastJumpDispatchedTime,
               abs(lastJumpDispatchedTime - targetTime) < minimumJumpDelta {
                return
            }
        }

        lastJumpDispatchDate = now
        lastJumpDispatchedTime = targetTime
        transportAnchorTime = targetTime
        transportAnchorDate = now

        Task { [seekAction] in
            await seekAction(targetTime)
        }
    }

    private func clampedTrackTime(_ time: TimeInterval) -> TimeInterval {
        guard trackDuration > 0 else {
            return max(0, time)
        }

        return min(max(0, time), trackDuration)
    }

    private func localizedMessage(for error: Error) -> String {
        if let localizedError = error as? LocalizedError,
           let message = localizedError.errorDescription,
           !message.isEmpty {
            return message
        }

        return error.localizedDescription
    }

    private func clearMarkerCaches() {
        if !projectedBeatMarkersCache.isEmpty {
            projectedBeatMarkersCache = []
        }
    }

    private func rebuildMarkerCaches() {
        guard let analysis else {
            clearMarkerCaches()
            return
        }

        let timelineDuration = max(0, trackDuration)
        let projected = analysis.projectedBeatMarkers(
            in: 0,
            duration: timelineDuration,
            includeNeighboringBeats: true,
            maxMarkerCount: 32_000
        )
        .sorted { lhs, rhs in
            if lhs.time == rhs.time {
                return lhs.index < rhs.index
            }
            return lhs.time < rhs.time
        }

        projectedBeatMarkersCache = projected
    }

    private func markerSlice(
        in window: WaveformDisplayWindow,
        markers: [BeatGridMarker],
        includeNeighboringBeats: Bool
    ) -> [BeatGridMarker] {
        guard !markers.isEmpty else {
            return []
        }

        let startTime = max(0, window.startTime)
        let endTime = max(startTime, startTime + max(0, window.duration))

        let lower = lowerBound(in: markers, time: startTime)
        let upper = upperBound(in: markers, time: endTime)

        var results: [BeatGridMarker] = []
        results.reserveCapacity(max(0, upper - lower) + 2)

        if includeNeighboringBeats,
           lower > 0 {
            results.append(markers[lower - 1])
        }

        if lower < upper {
            results.append(contentsOf: markers[lower..<upper])
        }

        if includeNeighboringBeats,
           upper < markers.count {
            results.append(markers[upper])
        }

        return results
    }

    private func lowerBound(in markers: [BeatGridMarker], time: TimeInterval) -> Int {
        var low = 0
        var high = markers.count

        while low < high {
            let mid = (low + high) / 2
            if markers[mid].time < time {
                low = mid + 1
            } else {
                high = mid
            }
        }

        return low
    }

    private func upperBound(in markers: [BeatGridMarker], time: TimeInterval) -> Int {
        var low = 0
        var high = markers.count

        while low < high {
            let mid = (low + high) / 2
            if markers[mid].time <= time {
                low = mid + 1
            } else {
                high = mid
            }
        }

        return low
    }

#if DEBUG
    func applyPreviewFixture(
        track: Track,
        analysis: TrackTimingAnalysis,
        renderSource: WaveformMetalRenderSource,
        transport: DeckTransportState,
        waveformWindowState: DeckWaveformWindowState,
        isJumpInteracting: Bool = false,
        jumpPreviewTime: TimeInterval? = nil
    ) {
        loadTask?.cancel()

        loadedTrack = track
        trackDuration = track.duration
        self.analysis = analysis
        self.renderSource = renderSource
        playbackStatus = transport.playbackStatus
        transportAnchorTime = transport.currentTime
        transportAnchorDate = nowProvider()
        transportAnchorRate = resolvedTransportProjectionRate(transport)
        steadyPlaybackRate = transport.steadyPlaybackRate
        isScratchActive = transport.isScratching
        cuePoint = transport.cuePoint
        loopState = transport.loopState
        self.waveformWindowState = waveformWindowState
        self.isOverviewInteracting = isJumpInteracting
        overviewInteractionTime = jumpPreviewTime
        isWaveformScratchInteracting = false
        isWaveformLoading = false
        waveformLoadProgress = 1
        waveformLoadError = nil
        isWaveformVisible = true
        rebuildMarkerCaches()
    }
#endif
}
