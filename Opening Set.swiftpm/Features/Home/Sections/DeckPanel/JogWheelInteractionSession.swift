import Foundation

struct JogWheelInteractionSession: Sendable {
    var lastScratchAngle: Double?
    var cumulativeScratchAngle: Double = 0
    var isInteracting = false
    var lastDragDate = Date()
    var touchAnchorTransportAngleRadians: Double = 0

    mutating func beginIfNeeded(anchorTransportAngleRadians: Double) -> Bool {
        guard !isInteracting else {
            return false
        }

        lastScratchAngle = nil
        cumulativeScratchAngle = 0
        touchAnchorTransportAngleRadians = anchorTransportAngleRadians
        isInteracting = true
        return true
    }

    @discardableResult
    mutating func applyDragAngle(_ nextAngle: Double) -> Double? {
        defer {
            lastScratchAngle = nextAngle
        }

        guard
            let lastScratchAngle,
            let angularStep = JogWheelTransportProjection.sanitizedUnwrappedAngularStep(
                fromRawDelta: nextAngle - lastScratchAngle
            )
        else {
            return nil
        }

        cumulativeScratchAngle += angularStep
        return angularStep
    }

    @discardableResult
    mutating func applyFinalDragAngle(_ finalAngle: Double) -> Double? {
        guard
            let lastScratchAngle,
            let angularStep = JogWheelTransportProjection.sanitizedUnwrappedAngularStep(
                fromRawDelta: finalAngle - lastScratchAngle
            )
        else {
            return nil
        }

        cumulativeScratchAngle += angularStep
        return angularStep
    }

    mutating func endInteraction(nextTouchAnchorTransportAngleRadians: Double) {
        lastScratchAngle = nil
        isInteracting = false
        cumulativeScratchAngle = 0
        touchAnchorTransportAngleRadians = nextTouchAnchorTransportAngleRadians
    }

    mutating func markDrag(at now: Date) {
        lastDragDate = now
    }

    func shouldEmitKeepAlive(at now: Date, interval: TimeInterval) -> Bool {
        now.timeIntervalSince(lastDragDate) >= interval
    }

    func scratchTargetOffsetSeconds() -> Double {
        JogWheelTransportProjection.targetOffsetSeconds(
            fromCumulativeAngle: cumulativeScratchAngle
        )
    }
}
