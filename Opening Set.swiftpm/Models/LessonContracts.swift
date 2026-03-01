import Foundation

struct LessonStateSnapshot: Codable, Equatable, Sendable {
    var deckStates: [DeckState]
    var mixerState: MixerState
    var progress: LessonProgressState
    var waveformWindows: [DeckWaveformWindowState]

    init(
        deckStates: [DeckState],
        mixerState: MixerState,
        progress: LessonProgressState,
        waveformWindows: [DeckWaveformWindowState] = []
    ) {
        self.deckStates = deckStates
        self.mixerState = mixerState
        self.progress = progress
        self.waveformWindows = waveformWindows
    }

    func deckState(for deckID: DeckID) -> DeckState? {
        deckStates.first { $0.deckID == deckID }
    }

    func waveformWindowState(for deckID: DeckID) -> DeckWaveformWindowState? {
        waveformWindows.first { $0.deckID == deckID }
    }
}

enum LessonRequirement: Codable, Hashable, Sendable, Identifiable {
    case trackLoaded(deck: DeckID)
    case bpmAnalyzed(deck: DeckID)
    case deckPlaying(deck: DeckID)
    case bpmAligned(maxDelta: Double)
    case eqBandInRange(deck: DeckID, band: MixerEQBand, range: ClosedRange<Double>)
    case crossfaderInRange(ClosedRange<Double>)

    var id: String {
        switch self {
        case .trackLoaded(let deck):
            return "trackLoaded-\(deck.rawValue)"
        case .bpmAnalyzed(let deck):
            return "bpmAnalyzed-\(deck.rawValue)"
        case .deckPlaying(let deck):
            return "deckPlaying-\(deck.rawValue)"
        case .bpmAligned(let maxDelta):
            return "bpmAligned-\(maxDelta)"
        case .eqBandInRange(let deck, let band, let range):
            return "eqRange-\(deck.rawValue)-\(band.rawValue)-\(range.lowerBound)-\(range.upperBound)"
        case .crossfaderInRange(let range):
            return "crossfaderRange-\(range.lowerBound)-\(range.upperBound)"
        }
    }

    var instruction: String {
        switch self {
        case .trackLoaded(let deck):
            return "Load a track on \(deck.title)."
        case .bpmAnalyzed(let deck):
            return "Wait for BPM analysis to finish on \(deck.title)."
        case .deckPlaying(let deck):
            return "Start playback on \(deck.title)."
        case .bpmAligned(let maxDelta):
            return "Align deck BPM within +/-\(maxDelta.formatted(.number.precision(.fractionLength(1)))) BPM using the tempo slider or SYNC button."
        case .eqBandInRange(let deck, let band, let range):
            return "\(deck.title) \(band.rawValue.uppercased()) EQ must be in \(formatted(range))."
        case .crossfaderInRange(let range):
            if range.lowerBound <= -1, range.upperBound <= -0.9 {
                return "Move crossfader all the way to Deck A before starting playback."
            }
            return "Move crossfader into \(formatted(range))."
        }
    }

    func isSatisfied(by snapshot: LessonStateSnapshot) -> Bool {
        switch self {
        case .trackLoaded(let deck):
            return snapshot.deckState(for: deck)?.loadedTrack != nil
        case .bpmAnalyzed(let deck):
            guard let bpm = snapshot.deckState(for: deck)?.transport.bpm else {
                return false
            }
            return bpm.isFinite && bpm > 0
        case .deckPlaying(let deck):
            return snapshot.deckState(for: deck)?.transport.playbackStatus == .playing
        case .bpmAligned(let maxDelta):
            guard
                let bpmA = snapshot.deckState(for: .deckA)?.effectiveBPM,
                let bpmB = snapshot.deckState(for: .deckB)?.effectiveBPM
            else {
                return false
            }
            return abs(bpmA - bpmB) <= maxDelta
        case .eqBandInRange(let deck, let band, let range):
            let channel = snapshot.mixerState.channelState(for: deck)
            return range.contains(channel.eqValue(for: band))
        case .crossfaderInRange(let range):
            return range.contains(snapshot.mixerState.crossfader)
        }
    }

    private func formatted(_ range: ClosedRange<Double>) -> String {
        let lowerBound = range.lowerBound.formatted(.number.precision(.fractionLength(2)))
        let upperBound = range.upperBound.formatted(.number.precision(.fractionLength(2)))
        return "\(lowerBound)...\(upperBound)"
    }
}

struct LessonStepContract: Codable, Equatable, Hashable, Sendable, Identifiable {
    let step: TutorialStep
    var unlockRequirements: [LessonRequirement]
    var completionRequirements: [LessonRequirement]

    var id: TutorialStep {
        step
    }
}

enum LessonStepGateStatus: String, Codable, CaseIterable, Sendable {
    case locked
    case ready
    case completed
}

struct LessonStepEvaluation: Codable, Equatable, Sendable {
    let step: TutorialStep
    let status: LessonStepGateStatus
    let missingUnlockRequirements: [LessonRequirement]
    let missingCompletionRequirements: [LessonRequirement]

    var blockingRequirements: [LessonRequirement] {
        if !missingUnlockRequirements.isEmpty {
            return missingUnlockRequirements
        }
        return missingCompletionRequirements
    }
}

protocol LessonGateEvaluating {
    func evaluate(
        step: TutorialStep,
        snapshot: LessonStateSnapshot,
        contract: LessonStepContract
    ) -> LessonStepEvaluation
}

protocol LessonProgressReducing {
    func advance(progress: LessonProgressState, evaluation: LessonStepEvaluation) -> LessonProgressState
}

struct DeterministicLessonGateEvaluator: LessonGateEvaluating {
    func evaluate(
        step: TutorialStep,
        snapshot: LessonStateSnapshot,
        contract: LessonStepContract
    ) -> LessonStepEvaluation {
        let missingUnlockRequirements = contract.unlockRequirements.filter {
            !$0.isSatisfied(by: snapshot)
        }

        guard missingUnlockRequirements.isEmpty else {
            return LessonStepEvaluation(
                step: step,
                status: .locked,
                missingUnlockRequirements: missingUnlockRequirements,
                missingCompletionRequirements: contract.completionRequirements
            )
        }

        let missingCompletionRequirements = contract.completionRequirements.filter {
            !$0.isSatisfied(by: snapshot)
        }
        let status: LessonStepGateStatus = missingCompletionRequirements.isEmpty ? .completed : .ready

        return LessonStepEvaluation(
            step: step,
            status: status,
            missingUnlockRequirements: [],
            missingCompletionRequirements: missingCompletionRequirements
        )
    }
}

struct DeterministicLessonProgressReducer: LessonProgressReducing {
    func advance(progress: LessonProgressState, evaluation: LessonStepEvaluation) -> LessonProgressState {
        guard evaluation.status == .completed, evaluation.step == progress.currentStep else {
            return progress
        }

        var nextProgress = progress
        nextProgress.markStepCompleted(evaluation.step)
        _ = nextProgress.advanceToNextStepIfPossible()
        return nextProgress
    }
}
