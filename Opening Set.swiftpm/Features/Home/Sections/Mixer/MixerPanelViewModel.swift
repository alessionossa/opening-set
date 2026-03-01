import Foundation
import Observation

@MainActor
@Observable
final class MixerPanelViewModel {
    private(set) var mixerState: MixerState
    private let audioService: HomeAudioService?
    private var stateTask: Task<Void, Never>?

    init(
        mixerState: MixerState,
        audioService: HomeAudioService? = nil
    ) {
        self.mixerState = mixerState
        self.audioService = audioService
    }

    convenience init(audioService: HomeAudioService) {
        self.init(
            mixerState: audioService.mixerState,
            audioService: audioService
        )
        bind(mixerStateStream: audioService.mixerStateStream())
    }

    func update(mixerState: MixerState) {
        guard self.mixerState != mixerState else { return }
        self.mixerState = mixerState
    }

    func setCrossfader(_ value: Double) {
        audioService?.setCrossfader(value)
    }

    func setEQ(_ value: Double, band: MixerEQBand, on deckID: DeckID) {
        audioService?.setEQ(value, band: band, on: deckID)
    }

    func setLevel(_ value: Double, on deckID: DeckID) {
        audioService?.setLevel(value, on: deckID)
    }

    func bind(mixerStateStream: AsyncStream<MixerState>) {
        stateTask?.cancel()
        stateTask = Task { @MainActor [weak self] in
            for await mixerState in mixerStateStream {
                self?.update(mixerState: mixerState)
            }
        }
    }

    isolated deinit {
        stateTask?.cancel()
    }
}
