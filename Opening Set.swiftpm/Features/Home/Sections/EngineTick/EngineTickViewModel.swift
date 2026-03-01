import Foundation
import Observation

@MainActor
@Observable
final class EngineTickViewModel {
    private(set) var formattedTimestamp: String?

    private var displayedSecond: Int?
    private var stateTask: Task<Void, Never>?

    init() {}

    convenience init(audioService: HomeAudioService) {
        self.init()
        bind(tickStream: audioService.transportTickStream())
    }

    func update(with tick: AudioEngineTransportTick) {
        let second = Int(tick.timestamp.rounded(.down))
        guard second != displayedSecond else { return }

        displayedSecond = second
        formattedTimestamp = Self.formatter.string(
            from: Date(timeIntervalSince1970: TimeInterval(second))
        )
    }

    func reset() {
        displayedSecond = nil
        formattedTimestamp = nil
    }

    func bind(tickStream: AsyncStream<AudioEngineTransportTick?>) {
        stateTask?.cancel()
        stateTask = Task { @MainActor [weak self] in
            for await tick in tickStream {
                guard let self else { return }
                if let tick {
                    self.update(with: tick)
                } else {
                    self.reset()
                }
            }
        }
    }

    isolated deinit {
        stateTask?.cancel()
    }

    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .medium
        return formatter
    }()
}
