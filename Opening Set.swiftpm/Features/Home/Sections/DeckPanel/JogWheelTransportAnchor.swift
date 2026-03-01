import Foundation
import SwiftUI

struct JogWheelTransportAnchor: Sendable {
    var time: TimeInterval = 0
    var rate: Double = 0
    var date = Date()

    mutating func refresh(
        currentTime: TimeInterval,
        resolvedRate: Double,
        at now: Date
    ) {
        time = max(0, currentTime)
        rate = resolvedRate
        date = now
    }

    func angle(
        at now: Date,
        transportCurrentTime: TimeInterval,
        isTransportAdvancing: Bool,
        isScratchAudible: Bool
    ) -> Angle {
        let projectedTime: TimeInterval
        if isScratchAudible {
            projectedTime = max(0, transportCurrentTime)
        } else {
            projectedTime = JogWheelTransportProjection.projectedTime(
                anchorTime: time,
                anchorDate: date,
                playbackRate: rate,
                isAdvancing: isTransportAdvancing,
                at: now
            )
        }

        return JogWheelTransportProjection.angle(forTransportTime: projectedTime)
    }
}
