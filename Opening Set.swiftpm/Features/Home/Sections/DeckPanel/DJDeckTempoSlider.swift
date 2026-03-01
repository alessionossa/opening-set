import SwiftUI

struct DJDeckTempoSlider: View {
    @Environment(\.homeWorkspaceLayoutProfile) private var layoutProfile

    @Binding var value: Double
    let deckID: DeckID
    var isEnabled: Bool = true
    var maxPercent: Double = DeckTransportState.maximumTempoAdjustmentPercent * 100

    @State private var isDragging = false
    @State private var lastTapTimestamp: TimeInterval?

    private let centerDetentZone: Double = 0.04
    private let centerSnapZone: Double = 0.07
    private let endSnapZone: Double = 0.035
    private let sideMarkerCount = 11
    private let doubleTapInterval: TimeInterval = 0.32
    private let tapMovementTolerance: CGFloat = 12

    private var topBottomPadding: CGFloat {
        layoutProfile.scaled(12, minimum: 8)
    }

    private var trackWidth: CGFloat {
        layoutProfile.scaled(9, minimum: 6)
    }

    private var markerThickness: CGFloat {
        layoutProfile.scaled(2, minimum: 1)
    }

    private var markerHorizontalPadding: CGFloat {
        layoutProfile.scaled(3, minimum: 2)
    }

    private var markerVerticalPadding: CGFloat {
        layoutProfile.scaled(2, minimum: 1)
    }

    private var markerColumnWidth: CGFloat {
        layoutProfile.scaled(14, minimum: 9)
    }

    private var handleSize: CGSize {
        CGSize(
            width: layoutProfile.scaled(34, minimum: 22),
            height: layoutProfile.scaled(20, minimum: 14)
        )
    }

    var body: some View {
        VStack(spacing: layoutProfile.scaled(4, minimum: 2)) {
            Text("+\(formattedMaxPercent)")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)

            GeometryReader { geometry in
                let clamped = clampedTempo(value)
                let laneHeight = max(1, geometry.size.height - (topBottomPadding * 2))
                let centerSegmentHeight = max(0, (laneHeight * CGFloat(abs(clamped))) / 2)

                ZStack {
                    RoundedRectangle(
                        cornerRadius: layoutProfile.scaled(12, minimum: 8),
                        style: .continuous
                    )
                    .fill(Color.black.opacity(0.7))

                    sideTickScale(laneHeight: laneHeight)

                    Capsule(style: .continuous)
                        .fill(Color.black.opacity(0.9))
                        .frame(width: trackWidth, height: laneHeight)
                        .overlay {
                            Capsule(style: .continuous)
                                .stroke(Color.white.opacity(0.14), lineWidth: 1)
                        }
                        .overlay {
                            if centerSegmentHeight > 0.001 {
                                Rectangle()
                                    .fill(DJTheme.accent(for: deckID).opacity(0.38))
                                    .frame(width: trackWidth, height: centerSegmentHeight)
                                    .offset(y: clamped >= 0 ? -(centerSegmentHeight / 2) : (centerSegmentHeight / 2))
                            }
                        }
                        .allowsHitTesting(false)

                    faderHandle
                        .offset(y: handleOffsetY(laneHeight: laneHeight, value: clamped))
                        .shadow(color: .black.opacity(0.42), radius: isDragging ? 9 : 5, y: 2)
                }
                .contentShape(Rectangle())
                .gesture(faderGesture(in: geometry.size.height))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Text("-\(formattedMaxPercent)")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
        }
        .opacity(isEnabled ? 1 : 0.55)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(deckID.title) tempo")
        .accessibilityValue(accessibilityValue)
        .accessibilityHint("Drag vertically to speed up or slow down deck tempo")
        .accessibilityAdjustableAction { direction in
            guard isEnabled else { return }

            switch direction {
            case .increment:
                value = shapedTempoValue(value + 0.05, final: false)
            case .decrement:
                value = shapedTempoValue(value - 0.05, final: false)
            @unknown default:
                break
            }
        }
    }

    private var formattedMaxPercent: String {
        let rounded = max(0, maxPercent).formatted(.number.precision(.fractionLength(0)))
        return rounded
    }

    private var accessibilityValue: String {
        let percent = clampedTempo(value) * max(0, maxPercent)

        if abs(percent) < 0.05 {
            return "Neutral"
        }

        let formatted = abs(percent).formatted(.number.precision(.fractionLength(1)))
        if percent > 0 {
            return "Plus \(formatted) percent"
        }

        return "Minus \(formatted) percent"
    }

    private var faderHandle: some View {
        RoundedRectangle(cornerRadius: layoutProfile.scaled(8, minimum: 5), style: .continuous)
            .fill(
                LinearGradient(
                    colors: [
                        Color.white.opacity(0.44),
                        Color(red: 0.28, green: 0.31, blue: 0.36),
                        Color(red: 0.18, green: 0.2, blue: 0.24)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .frame(width: handleSize.width, height: handleSize.height)
            .overlay {
                RoundedRectangle(cornerRadius: layoutProfile.scaled(8, minimum: 5), style: .continuous)
                    .stroke(Color.white.opacity(0.28), lineWidth: 1)
            }
            .overlay {
                Capsule(style: .continuous)
                    .fill(DJTheme.accent(for: deckID).opacity(isDragging ? 0.98 : 0.84))
                    .frame(
                        width: max(layoutProfile.scaled(14, minimum: 9), handleSize.width * 0.56),
                        height: layoutProfile.scaled(3.2, minimum: 2.2)
                    )
            }
    }

    private func sideTickScale(laneHeight: CGFloat) -> some View {
        HStack(spacing: 0) {
            tickColumn(laneHeight: laneHeight, alignLeading: false)

            Spacer(minLength: 0)

            tickColumn(laneHeight: laneHeight, alignLeading: true)
        }
        .padding(.horizontal, markerHorizontalPadding)
        .padding(.vertical, topBottomPadding)
        .allowsHitTesting(false)
    }

    private func tickColumn(laneHeight: CGFloat, alignLeading: Bool) -> some View {
        VStack(spacing: 0) {
            ForEach(0..<sideMarkerCount, id: \.self) { index in
                let style = markerStyle(for: index)
                Capsule(style: .continuous)
                    .fill(Color.white.opacity(style.opacity))
                    .frame(width: style.length, height: markerThickness)

                if index < (sideMarkerCount - 1) {
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(.vertical, markerVerticalPadding)
        .frame(
            width: markerColumnWidth,
            height: laneHeight,
            alignment: alignLeading ? .leading : .trailing
        )
    }

    private func markerStyle(for index: Int) -> (length: CGFloat, opacity: Double) {
        let firstIndex = 0
        let lastIndex = sideMarkerCount - 1
        let middleIndex = sideMarkerCount / 2

        if index == firstIndex || index == lastIndex || index == middleIndex {
            return (layoutProfile.scaled(12, minimum: 8), 0.72)
        }

        return (layoutProfile.scaled(7, minimum: 4), 0.3)
    }

    private func handleOffsetY(laneHeight: CGFloat, value: Double) -> CGFloat {
        let edgeTickCenterInset = markerVerticalPadding + (markerThickness / 2)
        let minY = -(laneHeight / 2) + edgeTickCenterInset
        let maxY = (laneHeight / 2) - edgeTickCenterInset
        let verticalProgress = (1 - value) / 2
        return minY + (CGFloat(verticalProgress) * (maxY - minY))
    }

    private func faderGesture(in availableHeight: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { dragValue in
                guard isEnabled else { return }

                let edgeTickCenterInset = markerVerticalPadding + (markerThickness / 2)
                let minY = topBottomPadding + edgeTickCenterInset
                let maxY = max(minY + 1, availableHeight - topBottomPadding - edgeTickCenterInset)
                let clampedY = max(minY, min(maxY, dragValue.location.y))
                let position = Double((clampedY - minY) / max(1, maxY - minY))
                let rawValue = 1 - (position * 2)

                value = shapedTempoValue(rawValue, final: false)
                isDragging = true
            }
            .onEnded { dragValue in
                value = shapedTempoValue(value, final: true)
                isDragging = false
                if isDoubleTap(translation: dragValue.translation) {
                    resetToCenter()
                }
            }
    }

    private func shapedTempoValue(_ rawValue: Double, final: Bool) -> Double {
        let clamped = clampedTempo(rawValue)
        let absolute = abs(clamped)

        if absolute <= centerDetentZone {
            return 0
        }

        if final {
            if absolute <= centerSnapZone {
                return 0
            }

            if absolute >= (1 - endSnapZone) {
                return clamped > 0 ? 1 : -1
            }
        }

        return clamped
    }

    private func clampedTempo(_ candidate: Double) -> Double {
        DeckTransportState.clampedTempoAdjustment(candidate)
    }

    private func resetToCenter() {
        guard isEnabled else { return }
        value = 0
        isDragging = false
    }

    private func isDoubleTap(translation: CGSize) -> Bool {
        let distanceSquared = (translation.width * translation.width) + (translation.height * translation.height)
        let toleranceSquared = tapMovementTolerance * tapMovementTolerance

        guard distanceSquared <= toleranceSquared else {
            lastTapTimestamp = nil
            return false
        }

        let now = Date.timeIntervalSinceReferenceDate
        if let previous = lastTapTimestamp, (now - previous) <= doubleTapInterval {
            lastTapTimestamp = nil
            return true
        }

        lastTapTimestamp = now
        return false
    }
}

#Preview("Tempo Slider") {
    DJDeckTempoSliderPreviewHost()
        .padding(20)
        .background(Color.black.opacity(0.9))
}

#Preview("Tempo Slider - Compact") {
    DJDeckTempoSlider(
        value: .constant(0.32),
        deckID: .deckB,
        maxPercent: DeckTransportState.maximumTempoAdjustmentPercent * 100
    )
    .frame(width: 44, height: 138)
    .environment(
        \.homeWorkspaceLayoutProfile,
        HomeWorkspaceLayoutProfile(size: CGSize(width: 1024, height: 768))
    )
    .padding(20)
    .background(Color.black.opacity(0.9))
}

#Preview("Tempo Slider - Tall Lane") {
    DJDeckTempoSlider(
        value: .constant(-0.46),
        deckID: .deckA,
        maxPercent: DeckTransportState.maximumTempoAdjustmentPercent * 100
    )
    .frame(width: 58, height: 320)
    .padding(20)
    .background(Color.black.opacity(0.9))
}

private struct DJDeckTempoSliderPreviewHost: View {
    @State private var deckATempo: Double = -0.28
    @State private var deckBTempo: Double = 0.37

    var body: some View {
        HStack(spacing: 18) {
            DJDeckTempoSlider(value: $deckATempo, deckID: .deckA)
                .frame(width: 58, height: 188)

            DJDeckTempoSlider(value: $deckBTempo, deckID: .deckB)
                .frame(width: 58, height: 188)
        }
    }
}
