import Foundation
import Observation

enum WaveformRenderSurfaceRole: String, Sendable {
    case zoom
    case overview
}

struct WaveformRenderSurfaceToken: Hashable, Sendable {
    fileprivate var rawValue: UUID

    init(rawValue: UUID = UUID()) {
        self.rawValue = rawValue
    }
}

@MainActor
@Observable
final class WaveformRenderCoordinator {
    private struct SurfaceRegistration: Sendable {
        var token: WaveformRenderSurfaceToken
        var deckID: DeckID
        var role: WaveformRenderSurfaceRole
        var isVisible: Bool
    }

    static let shared = WaveformRenderCoordinator()

    let frameClock: WaveformFrameClock
    let resourceCache: WaveformMetalResourceCache

    private(set) var frameDate: Date
    private(set) var frameTickCount: UInt64
    private(set) var droppedFrameCount: Int
    private(set) var rendererFailureCount: Int = 0

    private var surfacesByToken: [WaveformRenderSurfaceToken: SurfaceRegistration] = [:]
    private var isDeckAnimatingByID: [DeckID: Bool] = Dictionary(
        uniqueKeysWithValues: DeckID.allCases.map { ($0, false) }
    )

    init(
        frameClock: WaveformFrameClock = WaveformFrameClock(),
        resourceCache: WaveformMetalResourceCache = WaveformMetalResourceCache()
    ) {
        self.frameClock = frameClock
        self.resourceCache = resourceCache
        self.frameDate = frameClock.snapshot.frameDate
        self.frameTickCount = frameClock.snapshot.tickCount
        self.droppedFrameCount = frameClock.snapshot.droppedFrameCount

        frameClock.setFrameObserver { [weak self] snapshot in
            guard let self else {
                return
            }

            self.frameDate = snapshot.frameDate
            self.frameTickCount = snapshot.tickCount
            self.droppedFrameCount = snapshot.droppedFrameCount
        }
    }

    func registerSurface(deckID: DeckID, role: WaveformRenderSurfaceRole) -> WaveformRenderSurfaceToken {
        let token = WaveformRenderSurfaceToken()
        surfacesByToken[token] = SurfaceRegistration(
            token: token,
            deckID: deckID,
            role: role,
            isVisible: true
        )
        syncFrameClock()
        return token
    }

    func unregisterSurface(_ token: WaveformRenderSurfaceToken) {
        guard surfacesByToken.removeValue(forKey: token) != nil else {
            return
        }

        syncFrameClock()
    }

    func setSurfaceVisibility(_ token: WaveformRenderSurfaceToken, isVisible: Bool) {
        guard var registration = surfacesByToken[token] else {
            return
        }

        guard registration.isVisible != isVisible else {
            return
        }

        registration.isVisible = isVisible
        surfacesByToken[token] = registration
        syncFrameClock()
    }

    func setDeckAnimating(deckID: DeckID, isAnimating: Bool) {
        guard isDeckAnimatingByID[deckID] != isAnimating else {
            return
        }

        isDeckAnimatingByID[deckID] = isAnimating
        syncFrameClock()
    }

    func shouldRender(deckID: DeckID) -> Bool {
        (isDeckAnimatingByID[deckID] ?? false) && hasVisibleSurface(for: deckID)
    }

    func recordRendererFailure() {
        rendererFailureCount += 1
    }

    private func hasVisibleSurface(for deckID: DeckID) -> Bool {
        surfacesByToken.values.contains { $0.deckID == deckID && $0.isVisible }
    }

    private func syncFrameClock() {
        let shouldRunClock = DeckID.allCases.contains { shouldRender(deckID: $0) }

        if shouldRunClock {
            frameClock.start()
        } else {
            frameClock.stop()
        }
    }
}
