import Foundation

enum LessonFlowState: String, Codable, CaseIterable, Sendable {
    case notStarted
    case inProgress
    case completed
}

struct LessonProgressState: Codable, Equatable, Hashable, Sendable {
    var flowState: LessonFlowState
    var currentStep: TutorialStep
    var completedSteps: Set<TutorialStep>
    var lastUnlockedStep: TutorialStep

    init(
        flowState: LessonFlowState = .notStarted,
        currentStep: TutorialStep = .intro,
        completedSteps: Set<TutorialStep> = [],
        lastUnlockedStep: TutorialStep = .intro
    ) {
        self.flowState = flowState
        self.currentStep = currentStep
        self.completedSteps = completedSteps
        self.lastUnlockedStep = lastUnlockedStep
    }

    var isLessonCompleted: Bool {
        flowState == .completed
    }

    func isStepCompleted(_ step: TutorialStep) -> Bool {
        completedSteps.contains(step)
    }

    mutating func markStepCompleted(_ step: TutorialStep) {
        completedSteps.insert(step)
        if flowState == .notStarted {
            flowState = .inProgress
        }

        if let nextStep = step.nextStep {
            lastUnlockedStep = max(lastUnlockedStep, nextStep)
        } else {
            flowState = .completed
        }
    }

    @discardableResult
    mutating func advanceToNextStepIfPossible() -> TutorialStep? {
        guard let nextStep = currentStep.nextStep else {
            flowState = .completed
            return nil
        }
        currentStep = nextStep
        lastUnlockedStep = max(lastUnlockedStep, nextStep)
        if flowState == .notStarted {
            flowState = .inProgress
        }
        if nextStep == .summary {
            flowState = .completed
        }
        return nextStep
    }
}
