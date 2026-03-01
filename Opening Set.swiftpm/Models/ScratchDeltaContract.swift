import Foundation

enum ScratchDeltaContract {
    static let inputMagnitudeLimit: Double = 1
    static let aggregatedMagnitudeLimit: Double = 6
    static let significantDeltaThreshold: Double = 0.000_5

    static func normalizeInput(_ delta: Double) -> Double {
        guard delta.isFinite else {
            return 0
        }

        return max(-inputMagnitudeLimit, min(inputMagnitudeLimit, delta))
    }

    static func clampAggregated(_ delta: Double) -> Double {
        guard delta.isFinite else {
            return 0
        }

        return max(-aggregatedMagnitudeLimit, min(aggregatedMagnitudeLimit, delta))
    }

    static func accumulate(
        current: Double,
        nextInput: Double
    ) -> Double {
        clampAggregated(current + normalizeInput(nextInput))
    }
}
