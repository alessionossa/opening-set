import SwiftUI

struct DJChannelLevelFader: View {
    @Environment(\.homeWorkspaceLayoutProfile) private var layoutProfile

    @Binding var value: Double
    var accentColor: Color
    var isEnabled: Bool = true
    var accessibilityLabel: String = "Channel Level"

    @State private var isDragging = false

    private var handleSize: CGSize {
        CGSize(
            width: layoutProfile.scaled(40, minimum: 24),
            height: layoutProfile.scaled(24, minimum: 17)
        )
    }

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
        layoutProfile.scaled(16, minimum: 10)
    }

    private var markerOuterLength: CGFloat {
        layoutProfile.scaled(8, minimum: 5)
    }

    private var markerQuarterLength: CGFloat {
        layoutProfile.scaled(12, minimum: 8)
    }

    private var markerCenterLength: CGFloat {
        layoutProfile.scaled(16, minimum: 10)
    }

    private let sideMarkerCount = 9

    var body: some View {
        GeometryReader { geometry in
            let clampedValue = clamped(value)
            let laneHeight = max(1, geometry.size.height - (topBottomPadding * 2))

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
                    .overlay(alignment: .bottom) {
                        if clampedValue > 0.001 {
                            Capsule(style: .continuous)
                                .fill(accentColor.opacity(0.38))
                                .frame(
                                    width: trackWidth,
                                    height: laneHeight * CGFloat(clampedValue)
                                )
                        }
                    }
                    .allowsHitTesting(false)

                faderHandle
                    .offset(y: handleOffsetY(laneHeight: laneHeight, normalizedValue: clampedValue))
                    .shadow(color: .black.opacity(0.42), radius: isDragging ? 9 : 5, y: 2)
            }
            .contentShape(Rectangle())
            .gesture(faderGesture(in: geometry.size.height))
        }
        .opacity(isEnabled ? 1 : 0.55)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityValue(accessibilityValue)
        .accessibilityHint("Drag vertically to adjust channel level")
        .accessibilityAdjustableAction { direction in
            guard isEnabled else { return }

            switch direction {
            case .increment:
                value = clamped(value + 0.05)
            case .decrement:
                value = clamped(value - 0.05)
            @unknown default:
                break
            }
        }
    }

    private func sideTickScale(laneHeight: CGFloat) -> some View {
        HStack(spacing: 0) {
            tickColumn(
                laneHeight: laneHeight,
                alignLeading: false
            )

            Spacer(minLength: 0)

            tickColumn(
                laneHeight: laneHeight,
                alignLeading: true
            )
        }
        .padding(.horizontal, markerHorizontalPadding)
        .padding(.vertical, topBottomPadding)
        .allowsHitTesting(false)
    }

    private func tickColumn(
        laneHeight: CGFloat,
        alignLeading: Bool
    ) -> some View {
        VStack(spacing: 0) {
            ForEach(0..<sideMarkerCount, id: \.self) { index in
                let style = markerStyle(for: index)
                marker(length: style.length, opacity: style.opacity)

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

        if index == firstIndex || index == lastIndex {
            return (markerCenterLength, 0.7)
        }

        if index == middleIndex {
            return (markerQuarterLength, 0.5)
        }

        return (markerOuterLength, 0.3)
    }

    private func marker(length: CGFloat, opacity: Double) -> some View {
        Capsule(style: .continuous)
            .fill(Color.white.opacity(opacity))
            .frame(
                width: length,
                height: markerThickness
            )
    }

    private func handleOffsetY(laneHeight: CGFloat, normalizedValue: Double) -> CGFloat {
        let edgeTickCenterInset = markerVerticalPadding + (markerThickness / 2)
        let minY = -(laneHeight / 2) + edgeTickCenterInset
        let maxY = (laneHeight / 2) - edgeTickCenterInset
        return minY + (CGFloat(1 - normalizedValue) * (maxY - minY))
    }

    private var handleCornerRadius: CGFloat {
        layoutProfile.scaled(8, minimum: 5)
    }

    private var handleAccentLength: CGFloat {
        max(layoutProfile.scaled(14, minimum: 10), handleSize.width * 0.58)
    }

    private var handleAccentThickness: CGFloat {
        layoutProfile.scaled(3.2, minimum: 2.2)
    }

    private var faderHandle: some View {
        RoundedRectangle(cornerRadius: handleCornerRadius, style: .continuous)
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
                RoundedRectangle(cornerRadius: handleCornerRadius, style: .continuous)
                    .stroke(Color.white.opacity(0.28), lineWidth: 1)
            }
            .overlay {
                Capsule(style: .continuous)
                    .fill(accentColor.opacity(isDragging ? 0.98 : 0.84))
                    .frame(
                        width: handleAccentLength,
                        height: handleAccentThickness
                    )
            }
    }

    private var accessibilityValue: String {
        "\(Int(clamped(value) * 100)) percent"
    }

    private func faderGesture(in availableHeight: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { dragValue in
                guard isEnabled else { return }

                let edgeTickCenterInset = markerVerticalPadding + (markerThickness / 2)
                let minY = topBottomPadding + edgeTickCenterInset
                let maxY = max(minY + 1, availableHeight - topBottomPadding - edgeTickCenterInset)
                let clampedY = max(minY, min(maxY, dragValue.location.y))
                let normalized = 1 - Double((clampedY - minY) / max(1, maxY - minY))

                value = clamped(normalized)
                isDragging = true
            }
            .onEnded { _ in
                isDragging = false
            }
    }

    private func clamped(_ candidate: Double) -> Double {
        max(0, min(1, candidate))
    }
}

#Preview("Channel Level Fader") {
    DJChannelLevelFaderPreviewHost()
        .padding(20)
        .background(Color.black.opacity(0.9))
}

private struct DJChannelLevelFaderPreviewHost: View {
    @State private var level: Double = 0.78

    var body: some View {
        DJChannelLevelFader(
            value: $level,
            accentColor: DJTheme.accent(for: .deckA),
            accessibilityLabel: "Deck A Level"
        )
        .frame(width: 56, height: 166)
    }
}
