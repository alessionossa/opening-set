import CoreGraphics
import Foundation

enum WaveformScratchProjection {
    static let minimumWidthPoints: CGFloat = 1
    static let minimumZoomDuration: TimeInterval = 0.001

    /// Projection invariants:
    /// - Rightward drag (`deltaX > 0`) maps to reverse playback (negative target offset).
    /// - Leftward drag (`deltaX < 0`) maps to forward playback (positive target offset).
    /// - Equal drag fractions (`deltaX / width`) map equally regardless of view width.
    /// - Mapping is absolute from touch start (not an incremental per-event delta).
    static func targetOffsetSeconds(
        dragDisplacementX: CGFloat,
        viewWidth: CGFloat,
        zoomWindowDuration: TimeInterval
    ) -> Double {
        guard
            dragDisplacementX.isFinite,
            viewWidth.isFinite,
            zoomWindowDuration.isFinite
        else {
            return 0
        }

        guard viewWidth > minimumWidthPoints else {
            return 0
        }

        let resolvedDuration = max(zoomWindowDuration, minimumZoomDuration)
        let projectedOffset = -(Double(dragDisplacementX) / Double(viewWidth)) * resolvedDuration
        return ScratchTargetContract.sanitize(projectedOffset)
    }
}
