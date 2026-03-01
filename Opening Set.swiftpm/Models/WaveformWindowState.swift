import Foundation

enum WaveformWindowKind: String, Codable, CaseIterable, Sendable {
    case fullTrackOverview
    case playingZoom
}

enum WaveformDefaults {
    static let defaultOverviewBeatsVisible = 64
    static let defaultPlayingZoomBeatsVisible = 12
    static let defaultPlayingZoomBaseDuration: TimeInterval = 10
    static let defaultPlayingZoomFallbackDuration: TimeInterval = defaultPlayingZoomBaseDuration
    static let minimumPlayingZoomDuration: TimeInterval = 1.5
    static let maximumPlayingZoomDuration: TimeInterval = 14
    static let tempoCompensatesPlayingZoomDuration: Bool = true

    static func clampedPlayingZoomDuration(_ duration: TimeInterval) -> TimeInterval {
        min(max(duration, minimumPlayingZoomDuration), maximumPlayingZoomDuration)
    }

    static func resolvedPlayingZoomDuration(
        forSteadyPlaybackRate steadyPlaybackRate: Double
    ) -> TimeInterval {
        let baseDuration = defaultPlayingZoomBaseDuration
        guard tempoCompensatesPlayingZoomDuration else {
            return clampedPlayingZoomDuration(baseDuration)
        }

        guard steadyPlaybackRate.isFinite, steadyPlaybackRate > 0 else {
            return clampedPlayingZoomDuration(baseDuration)
        }

        return clampedPlayingZoomDuration(baseDuration * steadyPlaybackRate)
    }
}

struct WaveformWindow: Codable, Equatable, Hashable, Sendable {
    var kind: WaveformWindowKind
    var startTime: TimeInterval
    var duration: TimeInterval
    var focusTime: TimeInterval?
    // Kept for backward compatibility with previously persisted snapshots.
    // Zoom-width projection is now time-domain and does not use this value.
    var beatsVisible: Int

    init(
        kind: WaveformWindowKind,
        startTime: TimeInterval,
        duration: TimeInterval,
        focusTime: TimeInterval? = nil,
        beatsVisible: Int = WaveformDefaults.defaultPlayingZoomBeatsVisible
    ) {
        self.kind = kind
        self.startTime = max(0, startTime)
        self.duration = max(0.1, duration)
        self.focusTime = focusTime
        self.beatsVisible = max(1, beatsVisible)
    }

    var endTime: TimeInterval {
        startTime + duration
    }
}

struct DeckWaveformWindowState: Identifiable, Codable, Equatable, Hashable, Sendable {
    var deckID: DeckID
    var overview: WaveformWindow
    var playingZoom: WaveformWindow

    var id: DeckID {
        deckID
    }
}
