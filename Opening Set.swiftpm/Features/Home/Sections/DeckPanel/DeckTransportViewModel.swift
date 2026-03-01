import Foundation
import Observation

@MainActor
@Observable
final class DeckTransportViewModel {
    private(set) var playbackStatus: DeckPlaybackStatus
    private(set) var currentTime: TimeInterval
    private(set) var playbackRate: Double
    private(set) var tempoAdjustment: Double
    private(set) var isScratching: Bool

    var isTransportAdvancing: Bool {
        playbackStatus == .playing || isScratching
    }

    init(transport: DeckTransportState) {
        self.playbackStatus = transport.playbackStatus
        self.currentTime = transport.currentTime
        self.playbackRate = transport.playbackRate
        self.tempoAdjustment = transport.tempoAdjustment
        self.isScratching = transport.isScratching
    }

    func update(transport: DeckTransportState) {
        if playbackStatus != transport.playbackStatus {
            playbackStatus = transport.playbackStatus
        }

        if currentTime != transport.currentTime {
            currentTime = transport.currentTime
        }

        if playbackRate != transport.playbackRate {
            playbackRate = transport.playbackRate
        }

        if tempoAdjustment != transport.tempoAdjustment {
            tempoAdjustment = transport.tempoAdjustment
        }

        if isScratching != transport.isScratching {
            isScratching = transport.isScratching
        }
    }
}
