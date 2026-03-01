import Foundation
import SwiftUI

struct JogWheelTransportProjection: Sendable {
    // Kinematics
    static let rotationsPerSecondAtUnityRate: Double = 0.75
    static let platterSecondsPerRevolution: Double = 1.0 / rotationsPerSecondAtUnityRate
    static let radiansPerRevolution: Double = .pi * 2
    static let maximumPerEventAngularStep: Double = .pi * 1.4

    // Accessibility
    static let accessibilityStepSeconds: Double = 0.15

    // Stabilization
    static let interactionOffsetDeadbandRadians: Double = 0.000_8

    static func projectedTime(
        anchorTime: TimeInterval,
        anchorDate: Date,
        playbackRate: Double,
        isAdvancing: Bool,
        at date: Date
    ) -> TimeInterval {
        guard isAdvancing else {
            return max(0, anchorTime)
        }

        let elapsed = max(0, date.timeIntervalSince(anchorDate))
        let resolvedRate = playbackRate.isFinite ? playbackRate : 0
        return max(0, anchorTime + (elapsed * resolvedRate))
    }

    static func angle(forTransportTime time: TimeInterval) -> Angle {
        .degrees(max(0, time) * rotationsPerSecondAtUnityRate * 360)
    }

    static func targetOffsetSeconds(fromCumulativeAngle angle: Double) -> Double {
        let revolutions = angle / radiansPerRevolution
        let offsetSeconds = revolutions * platterSecondsPerRevolution
        return ScratchTargetContract.sanitize(offsetSeconds)
    }

    static func sanitizedUnwrappedAngularStep(fromRawDelta rawDelta: Double) -> Double? {
        guard rawDelta.isFinite else {
            return nil
        }

        var wrappedDelta = rawDelta
        while wrappedDelta > .pi {
            wrappedDelta -= .pi * 2
        }
        while wrappedDelta < -.pi {
            wrappedDelta += .pi * 2
        }

        guard abs(wrappedDelta) <= maximumPerEventAngularStep else {
            return nil
        }

        return wrappedDelta
    }

    static func interactionOffsetRadians(
        touchAnchorTransportAngleRadians: Double,
        cumulativeGestureAngleRadians: Double,
        transportAngleRadians: Double,
        isInteracting: Bool
    ) -> Double {
        guard isInteracting else {
            return 0
        }

        guard
            touchAnchorTransportAngleRadians.isFinite,
            cumulativeGestureAngleRadians.isFinite,
            transportAngleRadians.isFinite
        else {
            return 0
        }

        let desiredGestureAngle = touchAnchorTransportAngleRadians + cumulativeGestureAngleRadians
        return desiredGestureAngle - transportAngleRadians
    }

    static func stabilizedInteractionOffsetRadians(
        rawOffsetRadians: Double,
        previousOffsetRadians: Double
    ) -> Double {
        guard rawOffsetRadians.isFinite else {
            return 0
        }

        if abs(rawOffsetRadians) <= interactionOffsetDeadbandRadians {
            return 0
        }

        if abs(rawOffsetRadians - previousOffsetRadians) <= interactionOffsetDeadbandRadians {
            return previousOffsetRadians
        }

        return rawOffsetRadians
    }
}
