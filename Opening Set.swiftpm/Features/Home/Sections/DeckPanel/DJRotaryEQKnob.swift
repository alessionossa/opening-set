import SwiftUI

struct DJRotaryEQKnob: View {
    let band: MixerEQBand
    @Binding var value: Double
    var accentColor: Color
    var isEnabled: Bool = true
    var knobSize: CGFloat = 92
    var showsBandLabel: Bool = true
    var showsNumericValue: Bool = true
    var showsSideSliderPreview: Bool = false

    @State private var dragOriginValue: Double?
    @State private var isInteracting = false
    @State private var isSideSliderPresented = false
    @State private var lastTapTimestamp: TimeInterval?

    private let minimumAngle = -150.0
    private let maximumAngle = 150.0
    private let centerDetentZone = 0.045
    private let centerSnapZone = 0.08
    private let doubleTapInterval: TimeInterval = 0.32
    private let tapMovementTolerance: CGFloat = 10

    var body: some View {
        VStack(spacing: 8) {
            knobFace
                .frame(width: knobSize, height: knobSize)

            if showsBandLabel {
                Text(band.rawValue.uppercased())
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Color.white.opacity(0.66))
            }

            if showsNumericValue {
                Text(formattedValue)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .opacity(isEnabled ? 1 : 0.55)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(band.rawValue.capitalized) EQ")
        .accessibilityValue(formattedValue)
        .accessibilityHint("Drag up or down to adjust")
        .accessibilityAdjustableAction { direction in
            guard isEnabled else { return }

            switch direction {
            case .increment:
                value = clampedValue(value + 0.05)
            case .decrement:
                value = clampedValue(value - 0.05)
            @unknown default:
                break
            }
        }
    }

    private var isSliderVisible: Bool {
        isSideSliderPresented || showsSideSliderPreview
    }

    private var knobFace: some View {
        return knobDial
            .contentShape(Circle())
            .gesture(knobGesture)
            .overlay(alignment: .trailing) {
                sideSlider
                    .offset(x: knobSize * 0.7)
                    .scaleEffect(
                        x: isSliderVisible ? 1 : 0.12,
                        y: isSliderVisible ? 1 : 0.86,
                        anchor: .leading
                    )
                    .opacity(isSliderVisible ? 1 : 0)
                    .allowsHitTesting(isSliderVisible)
            }
            .zIndex(isSliderVisible ? 10 : 0)
    }

    private var knobDial: some View {
        let arcLineWidth = max(2.2, knobSize * 0.056)
        let arcPadding = max(2.5, knobSize * 0.1)
        let pointerHeight = max(10, knobSize * 0.24)
        let pointerWidth = max(2, knobSize * 0.04)
        let pointerOffset = -(knobSize * 0.27)
        let stopTickHeight = max(5, knobSize * 0.1)
        let stopTickWidth = max(1.4, knobSize * 0.022)
        let tickOrbitRadius = max(10, (knobSize / 2) - arcPadding - (stopTickHeight / 2) - 1)
        let centerAngle = 0.0
        let activeAngle = minimumAngle + ((maximumAngle - minimumAngle) * clampedValue(value))
        let highlightedArcStartAngle = min(centerAngle, activeAngle)
        let highlightedArcEndAngle = max(centerAngle, activeAngle)
        let shouldShowHighlightedArc = abs(activeAngle - centerAngle) > 0.001
        let centerCapSize = max(12, knobSize * 0.24)

        return ZStack {
            Circle()
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.27, green: 0.29, blue: 0.34),
                            Color(red: 0.12, green: 0.13, blue: 0.16)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )

            Circle()
                .strokeBorder(Color.white.opacity(isInteracting ? 0.2 : 0.12), lineWidth: 1)

            KnobMovementArc(
                startAngle: .degrees(minimumAngle),
                endAngle: .degrees(maximumAngle)
            )
            .stroke(
                Color.white.opacity(0.2),
                style: StrokeStyle(lineWidth: arcLineWidth, lineCap: .round)
            )
            .padding(arcPadding)

            if shouldShowHighlightedArc {
                KnobMovementArc(
                    startAngle: .degrees(highlightedArcStartAngle),
                    endAngle: .degrees(highlightedArcEndAngle)
                )
                .stroke(
                    accentColor.opacity(isInteracting ? 0.95 : 0.82),
                    style: StrokeStyle(lineWidth: arcLineWidth, lineCap: .round)
                )
                .padding(arcPadding)
            }

            Capsule(style: .continuous)
                .fill(Color.white.opacity(0.9))
                .frame(width: stopTickWidth + 0.4, height: stopTickHeight * 1.35)
                .offset(y: -tickOrbitRadius)
                .rotationEffect(.degrees(0))

            RoundedRectangle(cornerRadius: pointerWidth, style: .continuous)
                .fill(Color.white.opacity(0.95))
                .frame(width: pointerWidth, height: pointerHeight)
                .offset(y: pointerOffset)
                .rotationEffect(indicatorAngle)
                .shadow(color: .black.opacity(0.3), radius: 1.8, y: 0.8)

            Circle()
                .fill(Color.black.opacity(0.6))
                .frame(width: centerCapSize, height: centerCapSize)
                .overlay {
                    Circle()
                        .stroke(Color.white.opacity(0.16), lineWidth: 1)
                }
        }
        .shadow(color: .black.opacity(isInteracting ? 0.34 : 0.22), radius: isInteracting ? 5 : 3, y: 2)
    }

    private var sideSlider: some View {
        let trackHeight = max(72, knobSize * 1.34)
        let trackWidth = max(9, knobSize * 0.16)
        let clamped = clampedValue(value)
        let signedLevel = (clamped - 0.5) * 2
        let activeSegmentHeight = max(0, CGFloat(abs(signedLevel)) * (trackHeight))
        let activeSegmentOffset = signedLevel >= 0 ? -(activeSegmentHeight / 2) : (activeSegmentHeight / 2)
        let centerMarkerWidth = max(18, knobSize * 0.4)
        let directionLabelWidth = max(40, knobSize * 0.66)
        let sliderWidth = max(centerMarkerWidth, trackWidth + 8, directionLabelWidth)
        let directionHintSize = max(8, knobSize * 0.16)

        return VStack(spacing: max(4, knobSize * 0.06)) {
            Text("+100%")
                .layoutPriority(1)
                .font(.system(size: directionHintSize, weight: .bold, design: .rounded))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .foregroundStyle(accentColor.opacity(0.95))

            ZStack {
                Capsule(style: .continuous)
                    .fill(Color.black.opacity(0.9))
                    .frame(width: trackWidth, height: trackHeight)
                    .overlay {
                        VStack(spacing: 0) {
                            Rectangle()
                                .fill(accentColor.opacity(0.16))
                            Rectangle()
                                .fill(Color.white.opacity(0.06))
                        }
                        .clipShape(Capsule(style: .continuous))
                    }

                if activeSegmentHeight > 1 {
                    Rectangle()
                        .fill(clamped >= 0.5 ? accentColor.opacity(0.78) : Color.white.opacity(0.6))
                        .frame(width: trackWidth, height: activeSegmentHeight)
                        .offset(y: activeSegmentOffset)
                        .clipShape(Capsule(style: .continuous))
                }

                Rectangle()
                    .fill(Color.white.opacity(0.26))
                    .frame(width: trackWidth, height: 1)
            }
            .frame(width: sliderWidth, height: trackHeight)
            .contentShape(Rectangle())
            .gesture(sideSliderGesture(trackHeight: trackHeight))

            Text("-100%")
                .layoutPriority(1)
                .font(.system(size: directionHintSize, weight: .bold, design: .rounded))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .foregroundStyle(Color.white.opacity(0.72))
        }
        .frame(width: sliderWidth)
    }

    private var knobGesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { dragValue in
                guard isEnabled else { return }

                if dragOriginValue == nil {
                    dragOriginValue = clampedValue(value)
                }

                setSideSliderPresented(true)

                let origin = dragOriginValue ?? clampedValue(value)
                let translation = dragValue.translation
                let verticalDelta = -Double(translation.height)
                let horizontalDelta = Double(translation.width) * 0.25
                let nextValue = origin + ((verticalDelta + horizontalDelta) / 170)

                value = shapedValue(nextValue, final: false)
                isInteracting = true
            }
            .onEnded { dragValue in
                finishInteraction()
                if isDoubleTap(translation: dragValue.translation) {
                    resetToCenter()
                }
            }
    }

    private func sideSliderGesture(trackHeight: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { dragValue in
                guard isEnabled else { return }

                setSideSliderPresented(true)

                let clampedY = max(0, min(trackHeight, dragValue.location.y))
                let normalized = 1 - Double(clampedY / max(1, trackHeight))

                value = shapedValue(normalized, final: false)
                isInteracting = true
            }
            .onEnded { dragValue in
                finishInteraction()
                if isDoubleTap(translation: dragValue.translation) {
                    resetToCenter()
                }
            }
    }

    private var indicatorAngle: Angle {
        let progress = clampedValue(value)
        return .degrees(minimumAngle + ((maximumAngle - minimumAngle) * progress))
    }

    private var formattedValue: String {
        clampedValue(value).formatted(.number.precision(.fractionLength(2)))
    }

    private func clampedValue(_ candidate: Double) -> Double {
        max(0, min(1, candidate))
    }

    private func shapedValue(_ rawValue: Double, final: Bool) -> Double {
        let clamped = clampedValue(rawValue)
        let centerDistance = abs(clamped - 0.5)

        if centerDistance <= centerDetentZone {
            return 0.5
        }

        if final, centerDistance <= centerSnapZone {
            return 0.5
        }

        return clamped
    }

    private func finishInteraction() {
        dragOriginValue = nil
        isInteracting = false

        value = shapedValue(value, final: true)
        setSideSliderPresented(false)
    }

    private func setSideSliderPresented(_ isPresented: Bool) {
        guard isSideSliderPresented != isPresented else { return }

        let animation = Animation.spring(response: 0.24, dampingFraction: 0.84)
        withAnimation(animation) {
            isSideSliderPresented = isPresented
        }
    }

    private func resetToCenter() {
        guard isEnabled else { return }
        value = 0.5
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

#Preview("EQ Knobs") {
    DJRotaryEQKnobPreviewHost()
        .padding()
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(Color.black.opacity(0.9))
        )
        .padding()
}

#Preview("EQ Knob - Side Slider") {
    DJRotaryEQKnob(
        band: .mid,
        value: .constant(0.62),
        accentColor: DJTheme.accent(for: .deckA),
        knobSize: 52,
        showsBandLabel: true,
        showsNumericValue: false,
        showsSideSliderPreview: true
    )
    .padding()
    .background(Color.black.opacity(0.9))
}

#Preview("EQ Knob - Range Extremes") {
    HStack(spacing: 16) {
        DJRotaryEQKnob(
            band: .low,
            value: .constant(0),
            accentColor: DJTheme.accent(for: .deckA),
            knobSize: 52,
            showsNumericValue: false
        )
        DJRotaryEQKnob(
            band: .mid,
            value: .constant(0.5),
            accentColor: DJTheme.accent(for: .deckA),
            knobSize: 52,
            showsNumericValue: false
        )
        DJRotaryEQKnob(
            band: .high,
            value: .constant(1),
            accentColor: DJTheme.accent(for: .deckA),
            knobSize: 52,
            showsNumericValue: false
        )
    }
    .padding()
    .background(Color.black.opacity(0.9))
}

#Preview("EQ Knob - Compact") {
    HStack(spacing: 12) {
        DJRotaryEQKnob(
            band: .high,
            value: .constant(0.7),
            accentColor: DJTheme.accent(for: .deckA),
            knobSize: 40,
            showsNumericValue: false
        )
        DJRotaryEQKnob(
            band: .mid,
            value: .constant(0.5),
            accentColor: DJTheme.accent(for: .deckA),
            knobSize: 40,
            showsNumericValue: false,
            showsSideSliderPreview: true
        )
        DJRotaryEQKnob(
            band: .low,
            value: .constant(0.35),
            accentColor: DJTheme.accent(for: .deckA),
            knobSize: 40,
            showsNumericValue: false
        )
    }
    .padding()
    .background(Color.black.opacity(0.9))
}

private struct DJRotaryEQKnobPreviewHost: View {
    @State private var low = 0.32
    @State private var mid = 0.5
    @State private var high = 0.67

    var body: some View {
        HStack(spacing: 14) {
            DJRotaryEQKnob(
                band: .low,
                value: $low,
                accentColor: DJTheme.accent(for: .deckA),
                knobSize: 52,
                showsNumericValue: false
            )
            DJRotaryEQKnob(
                band: .mid,
                value: $mid,
                accentColor: DJTheme.accent(for: .deckA),
                knobSize: 52,
                showsNumericValue: false
            )
            DJRotaryEQKnob(
                band: .high,
                value: $high,
                accentColor: DJTheme.accent(for: .deckA),
                knobSize: 52,
                showsNumericValue: false
            )
        }
    }
}

private struct KnobMovementArc: Shape {
    let startAngle: Angle
    let endAngle: Angle

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let radius = min(rect.width, rect.height) / 2
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let startDegrees = startAngle.degrees
        let endDegrees = endAngle.degrees

        guard endDegrees > startDegrees else {
            return path
        }

        let step = 3.0
        var current = startDegrees
        var didMove = false

        while current <= endDegrees {
            let point = pointForTopBasedAngle(
                current,
                center: center,
                radius: radius
            )

            if didMove {
                path.addLine(to: point)
            } else {
                path.move(to: point)
                didMove = true
            }

            current += step
        }

        if current - step < endDegrees {
            path.addLine(
                to: pointForTopBasedAngle(
                    endDegrees,
                    center: center,
                    radius: radius
                )
            )
        }

        return path
    }

    private func pointForTopBasedAngle(
        _ degrees: Double,
        center: CGPoint,
        radius: CGFloat
    ) -> CGPoint {
        let radians = degrees * .pi / 180
        return CGPoint(
            x: center.x + (CGFloat(sin(radians)) * radius),
            y: center.y - (CGFloat(cos(radians)) * radius)
        )
    }
}
