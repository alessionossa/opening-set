import Foundation

enum MixerEQBand: String, Codable, CaseIterable, Sendable {
    case low
    case mid
    case high
}

struct MixerChannelState: Codable, Equatable, Hashable, Sendable {
    var level: Double
    var lowEQ: Double
    var midEQ: Double
    var highEQ: Double
    var isMuted: Bool

    init(
        level: Double = 1,
        lowEQ: Double = 0.5,
        midEQ: Double = 0.5,
        highEQ: Double = 0.5,
        isMuted: Bool = false
    ) {
        self.level = MixerChannelState.clamp(level, lower: 0, upper: 1)
        self.lowEQ = MixerChannelState.clamp(lowEQ, lower: 0, upper: 1)
        self.midEQ = MixerChannelState.clamp(midEQ, lower: 0, upper: 1)
        self.highEQ = MixerChannelState.clamp(highEQ, lower: 0, upper: 1)
        self.isMuted = isMuted
    }

    func eqValue(for band: MixerEQBand) -> Double {
        switch band {
        case .low:
            return lowEQ
        case .mid:
            return midEQ
        case .high:
            return highEQ
        }
    }

    static let neutral = MixerChannelState()

    private static func clamp(_ value: Double, lower: Double, upper: Double) -> Double {
        max(lower, min(upper, value))
    }
}

struct MixerState: Codable, Equatable, Hashable, Sendable {
    var crossfader: Double
    var channelA: MixerChannelState
    var channelB: MixerChannelState

    init(
        crossfader: Double = 0,
        channelA: MixerChannelState = .neutral,
        channelB: MixerChannelState = .neutral
    ) {
        self.crossfader = max(-1, min(1, crossfader))
        self.channelA = channelA
        self.channelB = channelB
    }

    func channelState(for deckID: DeckID) -> MixerChannelState {
        switch deckID {
        case .deckA:
            return channelA
        case .deckB:
            return channelB
        }
    }

    func crossfaderContribution(for deckID: DeckID) -> Double {
        Self.crossfaderContribution(for: deckID, crossfader: crossfader)
    }

    static func crossfaderContribution(for deckID: DeckID, crossfader: Double) -> Double {
        let resolvedCrossfader = crossfader.isFinite ? crossfader : 0
        let clampedCrossfader = max(-1, min(1, resolvedCrossfader))

        switch deckID {
        case .deckA:
            if clampedCrossfader <= 0 {
                return 1
            }

            return max(0, 1 - clampedCrossfader)
        case .deckB:
            if clampedCrossfader >= 0 {
                return 1
            }

            return max(0, 1 + clampedCrossfader)
        }
    }

    static let neutral = MixerState()
}
