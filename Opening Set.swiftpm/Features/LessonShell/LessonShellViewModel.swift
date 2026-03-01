import Foundation
import Observation

struct LessonLearnedAction: Equatable, Hashable, Sendable, Identifiable {
    let step: TutorialStep
    let symbolName: String
    let title: String
    let detail: String

    var id: TutorialStep {
        step
    }

    init?(step: TutorialStep) {
        switch step {
        case .intro:
            self.step = step
            self.symbolName = "sparkles"
            self.title = "Started the lesson journey"
            self.detail = "You moved from intro into the live DJ workspace."
        case .loadTracks:
            self.step = step
            self.symbolName = "music.note.list"
            self.title = "Loaded tracks on both decks"
            self.detail = "You selected music and prepared Deck A and Deck B."
        case .deckBasics:
            self.step = step
            self.symbolName = "play.circle.fill"
            self.title = "Set up deck playback"
            self.detail = "You waited for BPM analysis, parked the crossfader to Deck A, and started playback."
        case .beatmatch:
            self.step = step
            self.symbolName = "metronome"
            self.title = "Matched the deck BPMs"
            self.detail = "You aligned tempo manually or with the SYNC button."
        case .eqBalance:
            self.step = step
            self.symbolName = "slider.horizontal.3"
            self.title = "Balanced the incoming EQ"
            self.detail = "You shaped EQ to make room for a cleaner blend."
        case .crossfadeTransition:
            self.step = step
            self.symbolName = "arrow.left.and.right.circle.fill"
            self.title = "Completed your first crossfade"
            self.detail = "You moved energy from Deck A into Deck B with the crossfader."
        case .summary:
            return nil
        }
    }
}

struct LessonSummarySnapshot: Equatable, Sendable {
    var flowState: LessonFlowState
    var currentStepTitle: String
    var completedStepTitles: [String]
    var completedStepCount: Int
    var totalStepCount: Int
    var gateStatus: LessonStepGateStatus
    var missingRequirementInstructions: [String]
    var learnedActions: [LessonLearnedAction]

    var isFinalized: Bool {
        flowState == .completed
    }

    var canFinalize: Bool {
        !isFinalized && gateStatus == .completed
    }

    init(progress: LessonProgressState, evaluation: LessonStepEvaluation) {
        let orderedCompletedSteps = TutorialStep.instructionalSteps.filter { progress.completedSteps.contains($0) }

        self.flowState = progress.flowState
        self.currentStepTitle = progress.currentStep.title
        self.completedStepTitles = orderedCompletedSteps.map(\.title)
        self.completedStepCount = orderedCompletedSteps.count
        self.totalStepCount = TutorialStep.instructionalSteps.count
        self.gateStatus = evaluation.status
        self.missingRequirementInstructions = evaluation.blockingRequirements.map(\.instruction)
        self.learnedActions = orderedCompletedSteps.compactMap(LessonLearnedAction.init(step:))
    }
}

@MainActor
@Observable
final class LessonShellViewModel {
    private let homeViewModel: HomeViewModel
    private var lessonStateTask: Task<Void, Never>?
    private var navigationStateMachine: LessonShellNavigationStateMachine
    private var screenOverride: LessonShellScreen?

    private(set) var screen: LessonShellScreen
    private(set) var progress: LessonProgressState
    private(set) var evaluation: LessonStepEvaluation
    private(set) var summarySnapshot: LessonSummarySnapshot

    init(homeViewModel: HomeViewModel) {
        self.homeViewModel = homeViewModel

        let lessonState = homeViewModel.lessonService.lessonState
        let navigationStateMachine = LessonShellNavigationStateMachine(progress: lessonState.progress)

        self.progress = lessonState.progress
        self.evaluation = lessonState.evaluation
        self.navigationStateMachine = navigationStateMachine
        self.screen = navigationStateMachine.screen
        self.screenOverride = nil
        self.summarySnapshot = LessonSummarySnapshot(
            progress: lessonState.progress,
            evaluation: lessonState.evaluation
        )

        bind(lessonStateStream: homeViewModel.lessonService.lessonStateStream())
    }

    isolated deinit {
        lessonStateTask?.cancel()
    }

    var canAdvanceFromWorkspace: Bool {
        guard screen == .workspace else {
            return false
        }
        return evaluation.status == .completed
    }

    var isTutorialWorkspace: Bool {
        screen == .workspace
    }

    var isFreePlayWorkspace: Bool {
        screen == .freePlay
    }

    var workspaceGuidance: LessonWorkspaceGuidance? {
        guard isTutorialWorkspace else {
            return nil
        }

        guard let blockingRequirement = evaluation.blockingRequirements.first else {
            return nil
        }

        return LessonWorkspaceGuidanceMapper.guidance(for: blockingRequirement)
    }

    var workspaceGuidanceTargets: [LessonWorkspaceGuidanceTarget] {
        workspaceGuidance?.targets ?? []
    }

    var workspaceGuidanceTarget: LessonWorkspaceGuidanceTarget? {
        workspaceGuidanceTargets.first
    }

    var workspaceSecondaryGuidanceTargets: [LessonWorkspaceGuidanceTarget] {
        Array(workspaceGuidanceTargets.dropFirst())
    }

    var workspacePrimaryRequirementInstruction: String? {
        workspaceGuidance?.instruction
    }

    var workspaceAdvanceTitle: String {
        guard isTutorialWorkspace else {
            return "Continue"
        }

        guard canAdvanceFromWorkspace else {
            return "Complete Step to Continue"
        }

        guard let nextStep = progress.currentStep.nextStep else {
            return "Continue"
        }

        if nextStep == .summary {
            return "Open Summary"
        }

        return "Continue to \(nextStep.title)"
    }

    func startLesson() {
        clearScreenOverride()
        homeViewModel.advanceIfPossible()
    }

    func advanceLessonIfPossible() {
        guard isTutorialWorkspace else {
            return
        }

        homeViewModel.advanceIfPossible()
    }

    func finalizeLessonIfPossible() {
        clearScreenOverride()
        homeViewModel.advanceIfPossible()
    }

    func restartLesson() {
        clearScreenOverride()
        homeViewModel.restartLessonJourney()
    }

    func openFreePlayWorkspace() {
        screenOverride = .freePlay
        screen = .freePlay
    }

    func returnToSummary() {
        clearScreenOverride()
        navigationStateMachine.apply(progress: progress)
        screen = navigationStateMachine.screen
    }

    private func bind(lessonStateStream: AsyncStream<HomeLessonState>) {
        lessonStateTask?.cancel()
        lessonStateTask = Task { @MainActor [weak self] in
            for await lessonState in lessonStateStream {
                self?.update(lessonState: lessonState)
            }
        }
    }

    private func update(lessonState: HomeLessonState) {
        progress = lessonState.progress
        evaluation = lessonState.evaluation
        if let screenOverride {
            screen = screenOverride
        } else {
            navigationStateMachine.apply(progress: lessonState.progress)
            screen = navigationStateMachine.screen
        }
        summarySnapshot = LessonSummarySnapshot(
            progress: lessonState.progress,
            evaluation: lessonState.evaluation
        )
    }

    private func clearScreenOverride() {
        screenOverride = nil
    }
}
