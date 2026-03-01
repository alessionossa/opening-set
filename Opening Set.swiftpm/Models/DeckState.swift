import Foundation

enum DeckID: String, Codable, CaseIterable, Identifiable, Sendable {
    case deckA
    case deckB

    var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .deckA:
            return "Deck A"
        case .deckB:
            return "Deck B"
        }
    }

    var opposite: DeckID {
        switch self {
        case .deckA:
            return .deckB
        case .deckB:
            return .deckA
        }
    }
}

enum DeckPlaybackStatus: String, Codable, CaseIterable, Sendable {
    case stopped
    case paused
    case playing
}

struct LoopRange: Codable, Equatable, Hashable, Sendable {
    var startTime: TimeInterval
    var endTime: TimeInterval

    init?(startTime: TimeInterval, endTime: TimeInterval) {
        let boundedStart = max(0, startTime)
        let boundedEnd = max(0, endTime)
        guard boundedEnd > boundedStart else { return nil }
        self.startTime = boundedStart
        self.endTime = boundedEnd
    }

    var duration: TimeInterval {
        endTime - startTime
    }
}

struct LoopState: Codable, Equatable, Hashable, Sendable {
    var range: LoopRange?
    var isEnabled: Bool

    static let inactive = LoopState(range: nil, isEnabled: false)
}

struct DeckTransportState: Codable, Equatable, Hashable, Sendable {
    static let maximumTempoAdjustmentPercent: Double = 0.08

    var playbackStatus: DeckPlaybackStatus
    var currentTime: TimeInterval
    var playbackRate: Double
    var tempoAdjustment: Double
    var isScratching: Bool
    var cuePoint: TimeInterval?
    var bpm: Double?
    var loopState: LoopState

    init(
        playbackStatus: DeckPlaybackStatus = .stopped,
        currentTime: TimeInterval = 0,
        playbackRate: Double = 1,
        tempoAdjustment: Double = 0,
        isScratching: Bool = false,
        cuePoint: TimeInterval? = nil,
        bpm: Double? = nil,
        loopState: LoopState = .inactive
    ) {
        self.playbackStatus = playbackStatus
        self.currentTime = max(0, currentTime)
        self.playbackRate = playbackRate.isFinite ? playbackRate : 1
        self.tempoAdjustment = DeckTransportState.clampedTempoAdjustment(tempoAdjustment)
        self.isScratching = isScratching
        self.cuePoint = cuePoint
        self.bpm = bpm
        self.loopState = loopState
    }

    static let idle = DeckTransportState()

    var steadyPlaybackRate: Double {
        DeckTransportState.playbackRate(forTempoAdjustment: tempoAdjustment)
    }

    var tempoAdjustmentPercent: Double {
        tempoAdjustment * DeckTransportState.maximumTempoAdjustmentPercent * 100
    }

    static func clampedTempoAdjustment(_ value: Double) -> Double {
        guard value.isFinite else {
            return 0
        }

        return max(-1, min(1, value))
    }

    static func playbackRate(forTempoAdjustment value: Double) -> Double {
        let clampedAdjustment = clampedTempoAdjustment(value)
        let rawRate = 1 + (clampedAdjustment * maximumTempoAdjustmentPercent)
        return max(0.05, min(4, rawRate))
    }

    static func tempoAdjustment(forPlaybackRate value: Double) -> Double {
        guard value.isFinite, value > 0 else {
            return 0
        }

        let rawAdjustment = (value - 1) / maximumTempoAdjustmentPercent
        return clampedTempoAdjustment(rawAdjustment)
    }
}

struct DeckState: Identifiable, Codable, Equatable, Hashable, Sendable {
    var deckID: DeckID
    var loadedTrack: Track?
    var transport: DeckTransportState

    var id: DeckID {
        deckID
    }

    init(
        deckID: DeckID,
        loadedTrack: Track? = nil,
        transport: DeckTransportState = .idle
    ) {
        self.deckID = deckID
        self.loadedTrack = loadedTrack
        self.transport = transport
    }

    var resolvedBPM: Double? {
        transport.bpm
    }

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

        let effective = originalBPM * transport.steadyPlaybackRate
        guard effective.isFinite, effective > 0 else {
            return nil
        }

        return effective
    }

    var bpmDeltaFromOriginal: Double? {
        guard
            let effectiveBPM,
            let originalBPM
        else {
            return nil
        }

        return effectiveBPM - originalBPM
    }
}
