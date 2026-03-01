import Foundation

@MainActor
final class HomeEngineStateService {
    private let audioEngine: any TwoDeckAudioEngine

    private var onStateUpdate: (@MainActor (AudioEngineSnapshot) -> Void)?
    private var onTransportTick: (@MainActor (AudioEngineTransportTick) -> Void)?

    private var engineStateTask: Task<Void, Never>?
    private var transportTickTask: Task<Void, Never>?

    init(audioEngine: any TwoDeckAudioEngine) {
        self.audioEngine = audioEngine
    }

    isolated deinit {
        engineStateTask?.cancel()
        transportTickTask?.cancel()
    }

    func setStateUpdateHandler(
        _ handler: @escaping @MainActor (AudioEngineSnapshot) -> Void
    ) {
        onStateUpdate = handler
    }

    func setTransportTickHandler(
        _ handler: @escaping @MainActor (AudioEngineTransportTick) -> Void
    ) {
        onTransportTick = handler
    }

    func start() {
        stop()

        let engineStateStream = audioEngine.stateUpdates()
        engineStateTask = Task { [weak self] in
            for await state in engineStateStream {
                guard !Task.isCancelled else { return }
                guard let self else { return }
                self.onStateUpdate?(state)
            }
        }

        let transportTickStream = audioEngine.transportTicks()
        transportTickTask = Task { [weak self] in
            for await tick in transportTickStream {
                guard !Task.isCancelled else { return }
                guard let self else { return }
                self.onTransportTick?(tick)
            }
        }
    }

    func stop() {
        engineStateTask?.cancel()
        transportTickTask?.cancel()
        engineStateTask = nil
        transportTickTask = nil
    }
}
