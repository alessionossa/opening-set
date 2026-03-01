import CoreGraphics
import Foundation

struct WaveformPhraseLabelPlacement: Equatable, Sendable {
    var phraseNumber: Int
    var label: String
    var lineX: CGFloat
    var textX: CGFloat
    var textWidth: CGFloat
}

enum WaveformPhraseLabelLayout {
    static func placements(
        markers: [BeatGridMarker],
        window: WaveformDisplayWindow,
        width: CGFloat,
        labelOffsetFromLine: CGFloat = 3,
        leadingInset: CGFloat = 2,
        trailingInset: CGFloat = 2,
        minimumGap: CGFloat = 4
    ) -> [WaveformPhraseLabelPlacement] {
        guard width.isFinite, width > 0, window.duration > 0 else {
            return []
        }

        let sortedMarkers = markers.sorted { lhs, rhs in
            if lhs.time == rhs.time {
                return lhs.index < rhs.index
            }
            return lhs.time < rhs.time
        }

        var placements: [WaveformPhraseLabelPlacement] = []
        placements.reserveCapacity(sortedMarkers.count / 4)
        var lastLabelRightEdge = -CGFloat.greatestFiniteMagnitude

        for marker in sortedMarkers {
            guard marker.isDownbeat, marker.index >= 0 else {
                continue
            }

            let phraseNumber = (marker.index / 4) + 1
            guard phraseNumber > 0 else {
                continue
            }

            let lineX = lineXPosition(for: marker.time, window: window, width: width)
            guard lineX.isFinite else {
                continue
            }

            if lineX < -2 || lineX > width + 2 {
                continue
            }

            let label = String(phraseNumber)
            let textWidth = estimatedTextWidth(for: label)
            let maxX = width - trailingInset - textWidth
            guard maxX >= leadingInset else {
                continue
            }

            let preferredX = lineX + labelOffsetFromLine
            let clampedX = min(max(preferredX, leadingInset), maxX)
            if abs(clampedX - preferredX) > 10 {
                continue
            }
            if clampedX < lastLabelRightEdge + minimumGap {
                continue
            }

            placements.append(
                WaveformPhraseLabelPlacement(
                    phraseNumber: phraseNumber,
                    label: label,
                    lineX: lineX,
                    textX: clampedX,
                    textWidth: textWidth
                )
            )
            lastLabelRightEdge = clampedX + textWidth
        }

        return placements
    }

    private static func estimatedTextWidth(for label: String) -> CGFloat {
        let characterWidth: CGFloat = 7
        return (CGFloat(label.count) * characterWidth) + 2
    }

    private static func lineXPosition(
        for time: TimeInterval,
        window: WaveformDisplayWindow,
        width: CGFloat
    ) -> CGFloat {
        guard window.duration > 0 else {
            return 0
        }

        let normalized = (time - window.startTime) / window.duration
        return CGFloat(normalized) * width
    }
}
