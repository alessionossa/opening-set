import Foundation

enum LessonShellScreen: String, Codable, CaseIterable, Sendable {
    case intro
    case workspace
    case summary
    case freePlay
}

struct LessonShellNavigationStateMachine: Sendable {
    private(set) var screen: LessonShellScreen

    init(progress: LessonProgressState) {
        self.screen = Self.resolveScreen(progress: progress)
    }

    mutating func apply(progress: LessonProgressState) {
        screen = Self.resolveScreen(progress: progress)
    }

    static func resolveScreen(progress: LessonProgressState) -> LessonShellScreen {
        if progress.isLessonCompleted || progress.currentStep == .summary {
            return .summary
        }

        if progress.currentStep == .intro
            && progress.flowState == .notStarted
            && !progress.isStepCompleted(.intro) {
            return .intro
        }

        return .workspace
    }
}
