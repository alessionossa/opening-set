import Foundation
import Observation

#if canImport(UIKit)
import UIKit
#endif

struct WaveformFrameClockSnapshot: Equatable, Sendable {
    var frameDate: Date
    var tickCount: UInt64
    var droppedFrameCount: Int
    var estimatedCadenceHz: Double
}

@MainActor
protocol WaveformFrameClockDriving: AnyObject {
    var isRunning: Bool { get }
    var preferredFrameInterval: TimeInterval { get }
    func start(frameHandler: @escaping @MainActor (_ hostTime: CFTimeInterval) -> Void)
    func stop()
}

@MainActor
final class TimerWaveformFrameClockDriver: WaveformFrameClockDriving {
    private let frameInterval: TimeInterval
    private var timer: Timer?

    init(frameInterval: TimeInterval = 1.0 / 60.0) {
        self.frameInterval = max(1.0 / 240.0, frameInterval)
    }

    var isRunning: Bool {
        timer != nil
    }

    var preferredFrameInterval: TimeInterval {
        frameInterval
    }

    func start(frameHandler: @escaping @MainActor (CFTimeInterval) -> Void) {
        stop()

        let timer = Timer(timeInterval: frameInterval, repeats: true) { _ in
            Task { @MainActor in
                frameHandler(CFAbsoluteTimeGetCurrent())
            }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }
}

#if canImport(UIKit)
@MainActor
final class DisplayLinkWaveformFrameClockDriver: NSObject, WaveformFrameClockDriving {
    private var displayLink: CADisplayLink?
    private var frameHandler: (@MainActor (CFTimeInterval) -> Void)?

    var isRunning: Bool {
        displayLink != nil
    }

    var preferredFrameInterval: TimeInterval {
        1.0 / 60.0
    }

    func start(frameHandler: @escaping @MainActor (CFTimeInterval) -> Void) {
        stop()

        self.frameHandler = frameHandler
        let link = CADisplayLink(target: self, selector: #selector(step(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 120, preferred: 60)
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    func stop() {
        displayLink?.invalidate()
        displayLink = nil
        frameHandler = nil
    }

    @objc
    private func step(_ displayLink: CADisplayLink) {
        frameHandler?(displayLink.timestamp)
    }
}
#endif

@MainActor
@Observable
final class WaveformFrameClock {
    private static let cadenceSampleLimit = 120

    private(set) var snapshot: WaveformFrameClockSnapshot
    private(set) var isRunning: Bool = false

    private let driver: any WaveformFrameClockDriving
    private let nowProvider: @Sendable () -> Date

    private var cadenceSamples: [TimeInterval] = []
    private var lastHostTime: CFTimeInterval?
    private var frameObserver: (@MainActor (WaveformFrameClockSnapshot) -> Void)?

    init(
        driver: (any WaveformFrameClockDriving)? = nil,
        nowProvider: @escaping @Sendable () -> Date = Date.init
    ) {
#if canImport(UIKit)
        self.driver = driver ?? DisplayLinkWaveformFrameClockDriver()
#else
        self.driver = driver ?? TimerWaveformFrameClockDriver()
#endif
        self.nowProvider = nowProvider
        self.snapshot = WaveformFrameClockSnapshot(
            frameDate: nowProvider(),
            tickCount: 0,
            droppedFrameCount: 0,
            estimatedCadenceHz: 0
        )
    }

    func setFrameObserver(_ observer: (@MainActor (WaveformFrameClockSnapshot) -> Void)?) {
        frameObserver = observer
    }

    func start() {
        guard !isRunning else {
            return
        }

        isRunning = true
        driver.start { [weak self] hostTime in
            self?.handleFrame(hostTime: hostTime)
        }
    }

    func stop() {
        guard isRunning else {
            return
        }

        isRunning = false
        driver.stop()
        cadenceSamples.removeAll(keepingCapacity: false)
        lastHostTime = nil
    }

    func forceTick(frameDate: Date? = nil) {
        let timestamp = CFAbsoluteTimeGetCurrent()
        handleFrame(hostTime: timestamp, frameDate: frameDate)
    }

    private func handleFrame(hostTime: CFTimeInterval, frameDate forcedFrameDate: Date? = nil) {
        let safeFrameDate = forcedFrameDate ?? nowProvider()

        if let lastHostTime,
           hostTime > lastHostTime {
            let delta = hostTime - lastHostTime
            let expectedFrameInterval = max(1.0 / 240.0, driver.preferredFrameInterval)

            if delta > expectedFrameInterval * 1.5 {
                let skippedFrameEstimate = max(1, Int((delta / expectedFrameInterval).rounded(.down)) - 1)
                snapshot.droppedFrameCount += skippedFrameEstimate
            }

            cadenceSamples.append(delta)
            if cadenceSamples.count > Self.cadenceSampleLimit {
                cadenceSamples.removeFirst(cadenceSamples.count - Self.cadenceSampleLimit)
            }

            if !cadenceSamples.isEmpty {
                let averageDelta = cadenceSamples.reduce(0, +) / Double(cadenceSamples.count)
                snapshot.estimatedCadenceHz = averageDelta > 0 ? (1.0 / averageDelta) : 0
            }
        }

        lastHostTime = hostTime
        snapshot.tickCount &+= 1
        snapshot.frameDate = safeFrameDate

        frameObserver?(snapshot)
    }
}
