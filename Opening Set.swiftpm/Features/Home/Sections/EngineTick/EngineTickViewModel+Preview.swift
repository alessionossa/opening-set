#if DEBUG
import Foundation

extension EngineTickViewModel {
    static func fixture(
        timestamp: TimeInterval = 1_700_000_000
    ) -> EngineTickViewModel {
        let viewModel = EngineTickViewModel()
        viewModel.update(
            with: AudioEngineTransportTick(
                timestamp: timestamp,
                deckTimes: [:]
            )
        )
        return viewModel
    }
}
#endif
