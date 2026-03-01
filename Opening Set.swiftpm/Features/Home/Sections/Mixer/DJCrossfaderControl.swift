import SwiftUI

struct DJCrossfaderControl: View {
    @Environment(\.homeWorkspaceLayoutProfile) private var layoutProfile

    @Binding var value: Double
    var isEnabled: Bool = true

    @State private var isDragging = false
    @State private var lastTapTimestamp: TimeInterval?

    private let centerDetentZone: Double = 0.05
    private let endSnapZone: Double = 0.05
    private let doubleTapInterval: TimeInterval = 0.32
    private let tapMovementTolerance: CGFloat = 12

    private var handleWidth: CGFloat {
        layoutProfile.scaled(30, minimum: 22)
    }

    private var handleHeight: CGFloat {
        layoutProfile.scaled(56, minimum: 38)
    }

    private var laneHeight: CGFloat {
        layoutProfile.scaled(8, minimum: 5)
    }

    private var laneHorizontalInset: CGFloat {
        layoutProfile.scaled(16, minimum: 10)
    }

    private var markerWidth: CGFloat {
        layoutProfile.scaled(2, minimum: 1)
    }

    private var markerHorizontalPadding: CGFloat {
        layoutProfile.scaled(2, minimum: 1)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: layoutProfile.scaled(7, minimum: 4)) {
            HStack {
                Text("A")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(DJTheme.accent(for: .deckA))

                Spacer(minLength: 0)

                Text("B")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(DJTheme.accent(for: .deckB))
            }

            GeometryReader { geometry in
                let width = geometry.size.width
                let laneWidth = max(1, width - (laneHorizontalInset * 2))
                let halfLaneWidth = laneWidth / 2
                let clamped = clampedCrossfader(value)
                let normalized = (clamped + 1) / 2
                let leftContribution = DJTheme.crossfaderContribution(for: .deckA, crossfader: clamped)
                let rightContribution = DJTheme.crossfaderContribution(for: .deckB, crossfader: clamped)
                let leftFillWidth = max(0, halfLaneWidth * CGFloat(leftContribution))
                let rightFillWidth = max(0, halfLaneWidth * CGFloat(rightContribution))

                ZStack {
                    RoundedRectangle(cornerRadius: layoutProfile.scaled(12, minimum: 8), style: .continuous)
                        .fill(Color.black.opacity(0.7))

                    VStack(spacing: 0) {
                        markerStrip
                        Spacer(minLength: 0)
                        markerStrip
                    }
                    .padding(.horizontal, laneHorizontalInset)
                    .padding(.vertical, layoutProfile.scaled(12, minimum: 7))
                    .allowsHitTesting(false)

                    Capsule(style: .continuous)
                        .fill(Color.black.opacity(0.9))
                        .frame(width: laneWidth, height: laneHeight)
                        .overlay {
                            Capsule(style: .continuous)
                                .stroke(Color.white.opacity(0.14), lineWidth: 1)
                        }

                    HStack(spacing: 0) {
                        ZStack(alignment: .leading) {
                            Capsule(style: .continuous)
                                .fill(DJTheme.accent(for: .deckA).opacity(0.38))
                                .frame(width: leftFillWidth)
                        }
                        .frame(width: halfLaneWidth, alignment: .leading)

                        ZStack(alignment: .trailing) {
                            Capsule(style: .continuous)
                                .fill(DJTheme.accent(for: .deckB).opacity(0.38))
                                .frame(width: rightFillWidth)
                        }
                        .frame(width: halfLaneWidth, alignment: .trailing)
                    }
                    .frame(width: laneWidth, height: laneHeight)

                    crossfaderHandle
                        .offset(x: handleOffsetX(laneWidth: laneWidth, normalized: normalized))
                        .shadow(color: .black.opacity(0.42), radius: isDragging ? 9 : 5, y: 2)
                }
                .contentShape(Rectangle())
                .gesture(faderGesture(in: width))
            }
            .frame(height: layoutProfile.scaled(74, minimum: 48))
        }
        .opacity(isEnabled ? 1 : 0.55)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Crossfader")
        .accessibilityValue(accessibilityValue)
        .accessibilityHint("Drag horizontally to blend deck A and deck B")
        .accessibilityAdjustableAction { direction in
            guard isEnabled else { return }

            switch direction {
            case .increment:
                value = clampedCrossfader(value + 0.05)
            case .decrement:
                value = clampedCrossfader(value - 0.05)
            @unknown default:
                break
            }
        }
    }

    private var crossfaderHandle: some View {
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
            .frame(width: handleWidth, height: handleHeight)
            .overlay {
                RoundedRectangle(cornerRadius: layoutProfile.scaled(8, minimum: 5), style: .continuous)
                    .stroke(Color.white.opacity(0.28), lineWidth: 1)
            }
            .overlay {
                Capsule(style: .continuous)
                    .fill(Color(red: 0.16, green: 0.67, blue: 0.98).opacity(isDragging ? 0.98 : 0.84))
                    .frame(
                        width: layoutProfile.scaled(3.2, minimum: 2.2),
                        height: handleHeight * 0.72
                    )
            }
    }

    private var markerStrip: some View {
        HStack(spacing: 0) {
            marker(height: layoutProfile.scaled(8, minimum: 5), opacity: 0.7)
            Spacer(minLength: 0)
            marker(height: layoutProfile.scaled(12, minimum: 8), opacity: 0.3)
            Spacer(minLength: 0)
            marker(height: layoutProfile.scaled(16, minimum: 10), opacity: 0.7)
            Spacer(minLength: 0)
            marker(height: layoutProfile.scaled(12, minimum: 8), opacity: 0.3)
            Spacer(minLength: 0)
            marker(height: layoutProfile.scaled(8, minimum: 5), opacity: 0.7)
        }
        .padding(.horizontal, markerHorizontalPadding)
        .allowsHitTesting(false)
    }

    private func marker(height: CGFloat, opacity: Double) -> some View {
        Capsule(style: .continuous)
            .fill(Color.white.opacity(opacity))
            .frame(width: markerWidth, height: height)
    }

    private var accessibilityValue: String {
        let clamped = clampedCrossfader(value)

        if abs(clamped) < 0.01 {
            return "Center"
        }

        if clamped < 0 {
            return "\(Int(abs(clamped) * 100)) percent left"
        }

        return "\(Int(abs(clamped) * 100)) percent right"
    }

    private func handleOffsetX(laneWidth: CGFloat, normalized: Double) -> CGFloat {
        let edgeTickCenterInset = markerHorizontalPadding + (markerWidth / 2)
        let minX = -(laneWidth / 2) + edgeTickCenterInset
        let maxX = (laneWidth / 2) - edgeTickCenterInset
        return minX + (CGFloat(normalized) * (maxX - minX))
    }

    private func faderGesture(in width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { dragValue in
                guard isEnabled else { return }

                let clampedX = max(0, min(width, dragValue.location.x))
                let normalized = Double(clampedX / max(1, width))
                let rawValue = (normalized * 2) - 1

                value = shapedFaderValue(rawValue, final: false)
                isDragging = true
            }
            .onEnded { dragValue in
                value = shapedFaderValue(value, final: true)
                isDragging = false
                if isDoubleTap(translation: dragValue.translation) {
                    resetToCenter()
                }
            }
    }

    private func shapedFaderValue(_ rawValue: Double, final: Bool) -> Double {
        let clamped = clampedCrossfader(rawValue)
        let absolute = abs(clamped)

        if absolute <= centerDetentZone {
            return 0
        }

        if final {
            if absolute >= (1 - endSnapZone) {
                return clamped > 0 ? 1 : -1
            }

            if absolute <= 0.08 {
                return 0
            }
        }

        return clamped
    }

    private func clampedCrossfader(_ value: Double) -> Double {
        max(-1, min(1, value))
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

#Preview("Crossfader") {
    DJCrossfaderPreviewHost()
        .padding()
        .background(Color.black.opacity(0.9))
}

#Preview("Crossfader - Full A") {
    DJCrossfaderFixedPreview(initialValue: -1)
        .padding()
        .background(Color.black.opacity(0.9))
}

#Preview("Crossfader - Center") {
    DJCrossfaderFixedPreview(initialValue: 0)
        .padding()
        .background(Color.black.opacity(0.9))
}

#Preview("Crossfader - Full B") {
    DJCrossfaderFixedPreview(initialValue: 1)
        .padding()
        .background(Color.black.opacity(0.9))
}

private struct DJCrossfaderPreviewHost: View {
    @State private var value: Double = 0

    var body: some View {
        DJCrossfaderControl(value: $value)
            .frame(maxWidth: 360)
    }
}

private struct DJCrossfaderFixedPreview: View {
    @State private var value: Double

    init(initialValue: Double) {
        _value = State(initialValue: initialValue)
    }

    var body: some View {
        DJCrossfaderControl(value: $value)
            .frame(maxWidth: 360)
    }
}
