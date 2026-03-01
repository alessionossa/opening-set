import Foundation

@MainActor
final class LessonProgressService {
    private struct EvaluationFingerprint: Equatable {
        var step: TutorialStep
        var requirements: [LessonRequirement]
        var satisfaction: [Bool]
    }

    private let contractsByStep: [TutorialStep: LessonStepContract]
    private let gateEvaluator: any LessonGateEvaluating
    private let progressReducer: any LessonProgressReducing

    private(set) var evaluation: LessonStepEvaluation
    private var evaluationFingerprint: EvaluationFingerprint

    init(
        snapshot: LessonStateSnapshot,
        contracts: [LessonStepContract],
        gateEvaluator: any LessonGateEvaluating = DeterministicLessonGateEvaluator(),
        progressReducer: any LessonProgressReducing = DeterministicLessonProgressReducer()
    ) {
        self.contractsByStep = Dictionary(uniqueKeysWithValues: contracts.map { ($0.step, $0) })
        self.gateEvaluator = gateEvaluator
        self.progressReducer = progressReducer

        self.evaluation = Self.makeEvaluation(
            snapshot: snapshot,
            contractsByStep: self.contractsByStep,
            gateEvaluator: gateEvaluator
        )
        self.evaluationFingerprint = Self.makeEvaluationFingerprint(
            snapshot: snapshot,
            contractsByStep: self.contractsByStep
        )
    }

    var missingRequirements: [LessonRequirement] {
        evaluation.blockingRequirements
    }

    var canAdvance: Bool {
        evaluation.status == .completed
    }

    func refreshEvaluationIfNeeded(
        snapshot: LessonStateSnapshot,
        force: Bool = false
    ) -> Bool {
        let nextFingerprint = Self.makeEvaluationFingerprint(
            snapshot: snapshot,
            contractsByStep: contractsByStep
        )

        guard force || nextFingerprint != evaluationFingerprint else {
            return false
        }

        evaluationFingerprint = nextFingerprint
        evaluation = Self.makeEvaluation(
            snapshot: snapshot,
            contractsByStep: contractsByStep,
            gateEvaluator: gateEvaluator
        )
        return true
    }

    func advanceIfPossible(snapshot: inout LessonStateSnapshot) {
        guard canAdvance else { return }

        snapshot.progress = progressReducer.advance(
            progress: snapshot.progress,
            evaluation: evaluation
        )

        _ = refreshEvaluationIfNeeded(snapshot: snapshot, force: true)
    }

    func reset(snapshot: LessonStateSnapshot) {
        _ = refreshEvaluationIfNeeded(snapshot: snapshot, force: true)
    }

    private static func makeEvaluation(
        snapshot: LessonStateSnapshot,
        contractsByStep: [TutorialStep: LessonStepContract],
        gateEvaluator: any LessonGateEvaluating
    ) -> LessonStepEvaluation {
        let step = snapshot.progress.currentStep
        let contract = contract(for: step, contractsByStep: contractsByStep)

        return gateEvaluator.evaluate(step: step, snapshot: snapshot, contract: contract)
    }

    private static func makeEvaluationFingerprint(
        snapshot: LessonStateSnapshot,
        contractsByStep: [TutorialStep: LessonStepContract]
    ) -> EvaluationFingerprint {
        let step = snapshot.progress.currentStep
        let contract = contract(for: step, contractsByStep: contractsByStep)
        let requirements = contract.unlockRequirements + contract.completionRequirements

        return EvaluationFingerprint(
            step: step,
            requirements: requirements,
            satisfaction: requirements.map { $0.isSatisfied(by: snapshot) }
        )
    }

    private static func contract(
        for step: TutorialStep,
        contractsByStep: [TutorialStep: LessonStepContract]
    ) -> LessonStepContract {
        contractsByStep[step] ?? LessonStepContract(
            step: step,
            unlockRequirements: [],
            completionRequirements: []
        )
    }
}
