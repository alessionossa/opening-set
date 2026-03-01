import Foundation

struct HomeLessonState: Equatable, Sendable {
    var progress: LessonProgressState
    var evaluation: LessonStepEvaluation
}
