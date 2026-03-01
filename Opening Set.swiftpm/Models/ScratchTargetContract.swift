import Foundation

struct ScratchTargetContractValue: Equatable, Sendable {
    let offsetSeconds: Double

    init(offsetSeconds: Double) {
        self.offsetSeconds = ScratchTargetContract.sanitize(offsetSeconds)
    }
}

/// Contract for absolute scratch target offsets measured from touch-down.
/// Positive offsets move transport forward, negative offsets move in reverse.
enum ScratchTargetContract {
    /// Pathological guard only. Normal interaction should remain far within this bound.
    static let absoluteOffsetLimitSeconds: Double = 120
    static let significantChangeThreshold: Double = 0.000_2

    static func sanitize(_ offsetSeconds: Double) -> Double {
        guard offsetSeconds.isFinite else {
            return 0
        }

        return max(
            -absoluteOffsetLimitSeconds,
            min(absoluteOffsetLimitSeconds, offsetSeconds)
        )
    }

    static func hasSignificantChange(
        from previousOffset: Double,
        to nextOffset: Double
    ) -> Bool {
        abs(nextOffset - previousOffset) > significantChangeThreshold
    }
}
