import Foundation

@MainActor
final class HomeLessonService {
    private let initialProgress: LessonProgressState
    private var snapshot: LessonStateSnapshot
    private let lessonProgressService: LessonProgressService
    private let lessonStateBroadcaster = AsyncStreamBroadcaster<HomeLessonState>()

    private(set) var lessonState: HomeLessonState

    init(
        snapshot: LessonStateSnapshot,
        contracts: [LessonStepContract],
        gateEvaluator: any LessonGateEvaluating = DeterministicLessonGateEvaluator(),
        progressReducer: any LessonProgressReducing = DeterministicLessonProgressReducer()
    ) {
        let normalizedSnapshot = LessonStateSnapshot(
            deckStates: snapshot.deckStates,
            mixerState: snapshot.mixerState,
            progress: snapshot.progress,
            waveformWindows: []
        )

        self.initialProgress = snapshot.progress
        self.snapshot = normalizedSnapshot
        self.lessonProgressService = LessonProgressService(
            snapshot: normalizedSnapshot,
            contracts: contracts,
            gateEvaluator: gateEvaluator,
            progressReducer: progressReducer
        )
        self.lessonState = HomeLessonState(
            progress: normalizedSnapshot.progress,
            evaluation: lessonProgressService.evaluation
        )
    }

    var evaluation: LessonStepEvaluation {
        lessonState.evaluation
    }

    var missingRequirements: [LessonRequirement] {
        lessonState.evaluation.blockingRequirements
    }

    var canAdvance: Bool {
        lessonState.evaluation.status == .completed
    }

    func lessonStateStream() -> AsyncStream<HomeLessonState> {
        lessonStateBroadcaster.makeStream(initialValue: lessonState)
    }

    func applyAudioSnapshot(_ audioSnapshot: AudioEngineSnapshot) {
        var didChange = false

        if snapshot.deckStates != audioSnapshot.deckStates {
            snapshot.deckStates = audioSnapshot.deckStates
            didChange = true
        }

        if snapshot.mixerState != audioSnapshot.mixerState {
            snapshot.mixerState = audioSnapshot.mixerState
            didChange = true
        }

        guard didChange else {
            return
        }

        _ = lessonProgressService.refreshEvaluationIfNeeded(snapshot: snapshot)
        publishStateIfNeeded()
    }

    func advanceIfPossible() {
        lessonProgressService.advanceIfPossible(snapshot: &snapshot)
        publishStateIfNeeded(force: true)
    }

    func resetToInitialProgress() {
        snapshot.progress = initialProgress
        _ = lessonProgressService.refreshEvaluationIfNeeded(snapshot: snapshot, force: true)
        publishStateIfNeeded(force: true)
    }

    private func publishStateIfNeeded(force: Bool = false) {
        let nextState = HomeLessonState(
            progress: snapshot.progress,
            evaluation: lessonProgressService.evaluation
        )

        if force || nextState != lessonState {
            lessonState = nextState
            lessonStateBroadcaster.yield(nextState)
        }
    }
}
