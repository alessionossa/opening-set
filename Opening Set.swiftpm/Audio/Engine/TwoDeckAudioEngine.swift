import Foundation

struct AudioEngineSnapshot: Equatable, Sendable {
    var deckStates: [DeckState]
    var mixerState: MixerState

    init(deckStates: [DeckState], mixerState: MixerState) {
        self.deckStates = deckStates
        self.mixerState = mixerState
    }

    func deckState(for deckID: DeckID) -> DeckState? {
        deckStates.first { $0.deckID == deckID }
    }

    static let empty = AudioEngineSnapshot(
        deckStates: DeckID.allCases.map { DeckState(deckID: $0) },
        mixerState: .neutral
    )
}

struct AudioEngineTransportTick: Equatable, Sendable {
    var timestamp: TimeInterval
    var deckTimes: [DeckID: TimeInterval]

    func currentTime(for deckID: DeckID) -> TimeInterval {
        deckTimes[deckID] ?? 0
    }
}

struct DeckTransportCheckpoint: Identifiable, Codable, Equatable, Hashable, Sendable {
    var id: String
    var label: String
    var time: TimeInterval

    init(
        id: String,
        label: String,
        time: TimeInterval
    ) {
        self.id = id
        self.label = label
        self.time = max(0, time)
    }
}

enum DeckTransportJump: Codable, Equatable, Hashable, Sendable {
    case beats(Int)
    case phrases(Int)
    case checkpoint(DeckTransportCheckpoint)

    static let beatsPerPhrase = 16
}

struct AudioEngineTransportCommandResult: Equatable, Sendable {
    var deckID: DeckID
    var previousTime: TimeInterval
    var currentTime: TimeInterval
    var playbackStatus: DeckPlaybackStatus
    var loopState: LoopState
}

enum AudioEngineError: Error, LocalizedError, Equatable, Sendable {
    case deckNotLoaded(DeckID)
    case missingBPMForJump(DeckID)
    case invalidLoopRange(startTime: TimeInterval, endTime: TimeInterval)
    case loopRangeOutOfBounds(deckID: DeckID, range: LoopRange, duration: TimeInterval)
    case loopRangeNotSet(DeckID)
    case trackAssetNotFound(Track)
    case unsupportedTrackSource(TrackSource)
    case audioPipelineFailure(String)

    var errorDescription: String? {
        switch self {
        case .deckNotLoaded(let deckID):
            return "No track loaded on \(deckID.title)."
        case .missingBPMForJump(let deckID):
            return "\(deckID.title) is missing BPM data needed for beat or phrase jump."
        case .invalidLoopRange(let startTime, let endTime):
            return "Invalid loop range \(startTime.formatted())...\(endTime.formatted())."
        case .loopRangeOutOfBounds(let deckID, let range, let duration):
            return "\(deckID.title) loop range \(range.startTime.formatted())...\(range.endTime.formatted()) exceeds track duration \(duration.formatted())."
        case .loopRangeNotSet(let deckID):
            return "No loop range configured on \(deckID.title)."
        case .trackAssetNotFound(let track):
            return "Could not find audio asset for \(track.title)."
        case .unsupportedTrackSource(let source):
            return "Unsupported track source: \(source.kind.rawValue)."
        case .audioPipelineFailure(let message):
            return message
        }
    }
}

@MainActor
protocol TwoDeckAudioEngine: AnyObject {
    var state: AudioEngineSnapshot { get }
    func liveState() -> AudioEngineSnapshot

    func stateUpdates() -> AsyncStream<AudioEngineSnapshot>
    func transportTicks() -> AsyncStream<AudioEngineTransportTick>

    func load(track: Track, on deckID: DeckID) async throws
    func unload(deck deckID: DeckID) async
    func setOperationalBPM(
        _ bpm: Double?,
        on deckID: DeckID,
        expectedTrackID: Track.ID?
    ) async
    func play(deck deckID: DeckID) async throws
    func pause(deck deckID: DeckID) async
    func cue(deck deckID: DeckID) async
    func seek(deck deckID: DeckID, to time: TimeInterval) async throws -> AudioEngineTransportCommandResult
    func jump(deck deckID: DeckID, by jump: DeckTransportJump) async throws -> AudioEngineTransportCommandResult
    func setLoopRange(_ range: LoopRange, on deckID: DeckID) async throws -> AudioEngineTransportCommandResult
    func setLoopEnabled(_ isEnabled: Bool, on deckID: DeckID) async throws -> AudioEngineTransportCommandResult
    func clearLoop(on deckID: DeckID) async throws -> AudioEngineTransportCommandResult
    func setScratching(_ isScratching: Bool, on deckID: DeckID) async
    func setScratchTarget(_ targetOffsetSeconds: Double, on deckID: DeckID) async
    @available(*, deprecated, message: "Use setScratchTarget(_:on:) with absolute touch offset.")
    func setScratchDelta(_ delta: Double, on deckID: DeckID) async

    func setCrossfader(_ value: Double) async
    func setTempoAdjustment(_ value: Double, on deckID: DeckID) async
    func setChannelLevel(_ value: Double, on deckID: DeckID) async
    func setEQ(_ value: Double, band: MixerEQBand, on deckID: DeckID) async
}

extension TwoDeckAudioEngine {
    func liveState() -> AudioEngineSnapshot {
        state
    }

    func setOperationalBPM(_ bpm: Double?, on deckID: DeckID) async {
        await setOperationalBPM(
            bpm,
            on: deckID,
            expectedTrackID: nil
        )
    }

    func setLoopRange(
        startTime: TimeInterval,
        endTime: TimeInterval,
        on deckID: DeckID
    ) async throws -> AudioEngineTransportCommandResult {
        guard let range = LoopRange(startTime: startTime, endTime: endTime) else {
            throw AudioEngineError.invalidLoopRange(startTime: startTime, endTime: endTime)
        }
        return try await setLoopRange(range, on: deckID)
    }
}

extension AudioEngineSnapshot {
    init(lessonSnapshot: LessonStateSnapshot) {
        self.init(
            deckStates: lessonSnapshot.deckStates,
            mixerState: lessonSnapshot.mixerState
        )
    }
}
