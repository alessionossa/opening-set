import Foundation
import Observation

@MainActor
@Observable
final class HomeHeaderViewModel {
    private(set) var currentStepTitle: String
    private(set) var gateStatus: LessonStepGateStatus
    private(set) var missingRequirements: [LessonRequirement]
    private(set) var engineErrorMessage: String?

    private var audioEngineErrorMessage: String?
    private var trackPipelineErrorMessage: String?
    private var lessonStateTask: Task<Void, Never>?
    private var audioEngineErrorTask: Task<Void, Never>?
    private var trackPipelineErrorTask: Task<Void, Never>?

    convenience init(
        lessonService: HomeLessonService,
        audioService: HomeAudioService,
        trackPipelineService: HomeTrackPipelineService
    ) {
        let lessonState = lessonService.lessonState
        let audioErrorMessage = audioService.engineErrorMessage
        let trackPipelineErrorMessage = trackPipelineService.engineErrorMessage
        self.init(
            currentStepTitle: lessonState.progress.currentStep.title,
            gateStatus: lessonState.evaluation.status,
            missingRequirements: lessonState.evaluation.blockingRequirements,
            engineErrorMessage: Self.resolveErrorMessage(
                audioErrorMessage: audioErrorMessage,
                trackPipelineErrorMessage: trackPipelineErrorMessage
            )
        )
        self.audioEngineErrorMessage = audioErrorMessage
        self.trackPipelineErrorMessage = trackPipelineErrorMessage
        bind(lessonStateStream: lessonService.lessonStateStream())
        bind(audioEngineErrorMessageStream: audioService.engineErrorMessageStream())
        bind(trackPipelineErrorMessageStream: trackPipelineService.engineErrorMessageStream())
    }

    var canAdvance: Bool {
        gateStatus == .completed
    }

    init(
        currentStepTitle: String,
        gateStatus: LessonStepGateStatus,
        missingRequirements: [LessonRequirement],
        engineErrorMessage: String?
    ) {
        self.currentStepTitle = currentStepTitle
        self.gateStatus = gateStatus
        self.missingRequirements = missingRequirements
        self.engineErrorMessage = engineErrorMessage
    }

    func update(
        currentStepTitle: String,
        gateStatus: LessonStepGateStatus,
        missingRequirements: [LessonRequirement]
    ) {
        if self.currentStepTitle != currentStepTitle {
            self.currentStepTitle = currentStepTitle
        }

        if self.gateStatus != gateStatus {
            self.gateStatus = gateStatus
        }

        if self.missingRequirements != missingRequirements {
            self.missingRequirements = missingRequirements
        }
    }

    func update(lessonState: HomeLessonState) {
        update(
            currentStepTitle: lessonState.progress.currentStep.title,
            gateStatus: lessonState.evaluation.status,
            missingRequirements: lessonState.evaluation.blockingRequirements
        )
    }

    func update(engineErrorMessage: String?) {
        guard self.engineErrorMessage != engineErrorMessage else {
            return
        }

        self.engineErrorMessage = engineErrorMessage
    }

    func bind(lessonStateStream: AsyncStream<HomeLessonState>) {
        lessonStateTask?.cancel()
        lessonStateTask = Task { @MainActor [weak self] in
            for await lessonState in lessonStateStream {
                self?.update(lessonState: lessonState)
            }
        }
    }

    func bind(audioEngineErrorMessageStream: AsyncStream<String?>) {
        audioEngineErrorTask?.cancel()
        audioEngineErrorTask = Task { @MainActor [weak self] in
            for await message in audioEngineErrorMessageStream {
                self?.audioEngineErrorMessage = message
                self?.update(
                    engineErrorMessage: Self.resolveErrorMessage(
                        audioErrorMessage: self?.audioEngineErrorMessage,
                        trackPipelineErrorMessage: self?.trackPipelineErrorMessage
                    )
                )
            }
        }
    }

    func bind(trackPipelineErrorMessageStream: AsyncStream<String?>) {
        trackPipelineErrorTask?.cancel()
        trackPipelineErrorTask = Task { @MainActor [weak self] in
            for await message in trackPipelineErrorMessageStream {
                self?.trackPipelineErrorMessage = message
                self?.update(
                    engineErrorMessage: Self.resolveErrorMessage(
                        audioErrorMessage: self?.audioEngineErrorMessage,
                        trackPipelineErrorMessage: self?.trackPipelineErrorMessage
                    )
                )
            }
        }
    }

    private static func resolveErrorMessage(
        audioErrorMessage: String?,
        trackPipelineErrorMessage: String?
    ) -> String? {
        if let trackPipelineErrorMessage, !trackPipelineErrorMessage.isEmpty {
            return trackPipelineErrorMessage
        }

        if let audioErrorMessage, !audioErrorMessage.isEmpty {
            return audioErrorMessage
        }

        return nil
    }

    isolated deinit {
        lessonStateTask?.cancel()
        audioEngineErrorTask?.cancel()
        trackPipelineErrorTask?.cancel()
    }
}
