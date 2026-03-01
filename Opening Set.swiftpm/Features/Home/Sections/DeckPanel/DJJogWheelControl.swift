import SwiftUI

struct DJJogWheelControl: View {
    @Environment(\.homeWorkspaceLayoutProfile) private var layoutProfile

    private struct TransportSignature: Equatable {
        var currentTime: TimeInterval
        var playbackRate: Double
        var isAdvancing: Bool
        var isScratchAudible: Bool
    }

    let deckID: DeckID
    let isEnabled: Bool
    let isProminent: Bool
    let transportCurrentTime: TimeInterval
    let transportPlaybackRate: Double
    let isTransportAdvancing: Bool
    let isScratchAudible: Bool
    let currentTimeText: String
    let onScratchBegan: () -> Void
    let onScratchChanged: (Double) -> Void
    let onScratchEnded: () -> Void
    var diameter: CGFloat? = nil

    @State private var interactionSession = JogWheelInteractionSession()
    @State private var interactionOffset = Angle.zero
    @State private var transportAnchor = JogWheelTransportAnchor()

    var body: some View {
        TimelineView(
            .animation(minimumInterval: timelineMinimumInterval, paused: !shouldAnimateTimeline)
        ) { context in
            GeometryReader { geometry in
                let size = min(geometry.size.width, geometry.size.height)
                let transportAngle = transportAngle(at: context.date)
                let displayAngle = transportAngle + interactionOffset
                let motionAccentVisible = isEnabled && isProminent

                jogSurface(
                    size: size,
                    displayAngle: displayAngle,
                    motionAccentVisible: motionAccentVisible
                )
                .contentShape(Circle())
                .gesture(jogGesture(in: geometry.size))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(deckID.title) jog wheel")
                .accessibilityValue(isEnabled ? currentTimeText : "Locked")
                .accessibilityHint("Rotate to scratch deck timing")
                .accessibilityAdjustableAction { direction in
                    guard isEnabled else { return }

                    onScratchBegan()
                    switch direction {
                    case .increment:
                        onScratchChanged(JogWheelTransportProjection.accessibilityStepSeconds)
                    case .decrement:
                        onScratchChanged(-JogWheelTransportProjection.accessibilityStepSeconds)
                    @unknown default:
                        break
                    }
                    onScratchEnded()
                }
                .onChange(of: context.date) { _, nextDate in
                    handleTimelineTick(at: nextDate)
                }
            }
        }
        .frame(width: resolvedDiameter, height: resolvedDiameter)
        .opacity(isEnabled ? 1 : 0.7)
        .onAppear {
            let now = Date()
            refreshTransportAnchor(at: now)
            interactionSession.markDrag(at: now)
        }
        .onChange(of: transportSignature) { _, _ in
            let now = Date()
            refreshTransportAnchor(at: now)
            if interactionSession.isInteracting {
                updateInteractionOffset(at: now)
            }
        }
    }

    private func jogSurface(
        size: CGFloat,
        displayAngle: Angle,
        motionAccentVisible: Bool
    ) -> some View {
        ZStack {
            Circle()
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.42, green: 0.43, blue: 0.47).opacity(isEnabled ? 0.7 : 0.35),
                            Color.black.opacity(0.94)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )

            platterTexture(size: size, displayAngle: displayAngle)

            Circle()
                .strokeBorder(Color.white.opacity(isEnabled ? 0.22 : 0.1), lineWidth: 1)

            Circle()
                .strokeBorder(
                    DJTheme.accent(for: deckID).opacity(motionAccentVisible ? 0.7 : 0.3),
                    lineWidth: 2
                )
                .padding(5)

            rotatingIndicator(
                size: size,
                displayAngle: displayAngle,
                isVisible: motionAccentVisible
            )

            centerCap(size: size)

            centerContent
        }
        .overlay {
            Circle()
                .strokeBorder(
                    Color.white.opacity(motionAccentVisible ? 0.32 : 0.14),
                    lineWidth: 2
                )
                .padding(size * 0.34)
        }
    }

    private func centerCap(size: CGFloat) -> some View {
        Circle()
            .fill(
                LinearGradient(
                    colors: [
                        Color.black.opacity(0.94),
                        Color.white.opacity(0.05)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .frame(width: size * 0.44, height: size * 0.44)
            .overlay {
                Circle()
                    .stroke(Color.white.opacity(0.14), lineWidth: 1)
            }
    }

    @ViewBuilder
    private var centerContent: some View {
        if isEnabled {
            Text(currentTimeText)
                .font(.caption.monospacedDigit().weight(.semibold))
                .foregroundStyle(.secondary)
        } else {
            VStack(spacing: 6) {
                Image(systemName: "arrow.down.circle")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text("Load Track")
                    .font(.caption.weight(.semibold))
                Text("Jog Unavailable")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func platterTexture(size: CGFloat, displayAngle: Angle) -> some View {
        Image("grain", bundle: .main)
            .resizable()
            .scaledToFill()
            .frame(width: size * 0.88, height: size * 0.88)
            .clipShape(Circle())
            .rotationEffect(displayAngle)
            //.contrast(isEnabled ? 1.22 : 1.08)
            .opacity(isEnabled ? 0.6 : 0.4)
            .blendMode(.softLight)
            .allowsHitTesting(false)
    }

    private func rotatingIndicator(
        size: CGFloat,
        displayAngle: Angle,
        isVisible: Bool
    ) -> some View {
        Capsule(style: .continuous)
            .fill(DJTheme.accent(for: deckID).opacity(isVisible ? 0.9 : 0.42))
            .frame(width: max(2.5, size * 0.018), height: size * 0.19)
            .offset(y: -(size * 0.33))
            .rotationEffect(displayAngle)
            .shadow(
                color: DJTheme.accent(for: deckID).opacity(isVisible ? 0.36 : 0.16),
                radius: isVisible ? 7 : 3
            )
            .allowsHitTesting(false)
    }

    private func jogGesture(in size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { dragValue in
                guard isEnabled else { return }

                let now = Date()
                let nextAngle = angle(for: dragValue.location, in: size)

                handleGestureBeganIfNeeded(at: now)

                if interactionSession.applyDragAngle(nextAngle) != nil {
                    onScratchChanged(scratchTargetOffsetSeconds())
                }

                updateInteractionOffset(at: now)
                interactionSession.markDrag(at: now)
            }
            .onEnded { dragValue in
                guard isEnabled else { return }

                let now = Date()
                let finalAngle = angle(for: dragValue.location, in: size)
                if interactionSession.applyFinalDragAngle(finalAngle) != nil {
                    onScratchChanged(scratchTargetOffsetSeconds())
                }

                updateInteractionOffset(at: now)
                finalizeGesture(at: now)
                onScratchEnded()
            }
    }

    private func handleGestureBeganIfNeeded(at now: Date) {
        guard !interactionSession.isInteracting else {
            return
        }

        interactionOffset = .zero
        let touchAnchorTransportAngleRadians = transportAngle(at: now).radians
        if interactionSession.beginIfNeeded(
            anchorTransportAngleRadians: touchAnchorTransportAngleRadians
        ) {
            onScratchBegan()
        }
    }

    private func finalizeGesture(at now: Date) {
        interactionSession.endInteraction(
            nextTouchAnchorTransportAngleRadians: transportAngle(at: now).radians
        )
        interactionOffset = .zero
        refreshTransportAnchor(at: now)
        interactionSession.markDrag(at: now)
    }

    private func handleTimelineTick(at nextDate: Date) {
        guard interactionSession.isInteracting else {
            return
        }

        updateInteractionOffset(at: nextDate)
        if interactionSession.shouldEmitKeepAlive(
            at: nextDate,
            interval: interactionKeepAliveInterval
        ) {
            onScratchChanged(scratchTargetOffsetSeconds())
            interactionSession.markDrag(at: nextDate)
        }
    }

    private func angle(for location: CGPoint, in size: CGSize) -> Double {
        let center = CGPoint(x: size.width * 0.5, y: size.height * 0.5)
        return atan2(location.y - center.y, location.x - center.x)
    }

    private var transportSignature: TransportSignature {
        TransportSignature(
            currentTime: transportCurrentTime,
            playbackRate: transportPlaybackRate,
            isAdvancing: isTransportAdvancing,
            isScratchAudible: isScratchAudible
        )
    }

    private var timelineMinimumInterval: TimeInterval {
        if interactionSession.isInteracting || isScratchAudible {
            return 1.0 / 60.0
        }
        return 1.0 / 30.0
    }

    private var interactionKeepAliveInterval: TimeInterval {
        1.0 / 60.0
    }

    private var shouldAnimateTimeline: Bool {
        interactionSession.isInteracting
            || isTransportAdvancing
            || abs(interactionOffset.radians) > 0.000_1
    }

    private var resolvedDiameter: CGFloat {
        guard let diameter, diameter.isFinite, diameter > 0 else {
            let fallback = max(layoutProfile.jogWheelDiameter, layoutProfile.jogWheelMinimumDiameter)
            return min(fallback, layoutProfile.jogWheelMaximumDiameter)
        }

        return max(1, diameter)
    }

    private var resolvedTransportRate: Double {
        guard isTransportAdvancing || isScratchAudible else {
            return 0
        }

        guard transportPlaybackRate.isFinite else {
            return 0
        }

        return max(-4, min(4, transportPlaybackRate))
    }

    private func refreshTransportAnchor(at now: Date) {
        transportAnchor.refresh(
            currentTime: transportCurrentTime,
            resolvedRate: resolvedTransportRate,
            at: now
        )
    }

    private func transportAngle(at date: Date) -> Angle {
        transportAnchor.angle(
            at: date,
            transportCurrentTime: transportCurrentTime,
            isTransportAdvancing: isTransportAdvancing,
            isScratchAudible: isScratchAudible
        )
    }

    private func scratchTargetOffsetSeconds() -> Double {
        interactionSession.scratchTargetOffsetSeconds()
    }

    private func updateInteractionOffset(at date: Date) {
        let transportRadians = transportAngle(at: date).radians
        let rawOffset = JogWheelTransportProjection.interactionOffsetRadians(
            touchAnchorTransportAngleRadians: interactionSession.touchAnchorTransportAngleRadians,
            cumulativeGestureAngleRadians: interactionSession.cumulativeScratchAngle,
            transportAngleRadians: transportRadians,
            isInteracting: interactionSession.isInteracting
        )
        let nextOffset = JogWheelTransportProjection.stabilizedInteractionOffsetRadians(
            rawOffsetRadians: rawOffset,
            previousOffsetRadians: interactionOffset.radians
        )

        if abs(nextOffset) < 0.000_1 {
            if interactionOffset != .zero {
                interactionOffset = .zero
            }
            return
        }

        if nextOffset != interactionOffset.radians {
            interactionOffset = .radians(nextOffset)
        }
    }
}

#Preview("Jog Wheel - Loaded") {
    DJJogWheelPreviewHost(isEnabled: true)
        .padding()
        .background(Color.black.opacity(0.9))
}

#Preview("Jog Wheel - Unloaded") {
    DJJogWheelPreviewHost(isEnabled: false)
        .padding()
        .background(Color.black.opacity(0.9))
}

private struct DJJogWheelPreviewHost: View {
    let isEnabled: Bool
    @State private var time = 42.3
    @State private var scratchAnchorTime = 42.3

    var body: some View {
        DJJogWheelControl(
            deckID: .deckA,
            isEnabled: isEnabled,
            isProminent: isEnabled,
            transportCurrentTime: time,
            transportPlaybackRate: 1,
            isTransportAdvancing: true,
            isScratchAudible: false,
            currentTimeText: previewFormattedTime(time),
            onScratchBegan: {
                scratchAnchorTime = time
            },
            onScratchChanged: { targetOffsetSeconds in
                time = max(0, scratchAnchorTime + targetOffsetSeconds)
            },
            onScratchEnded: {}
        )
    }

    private func previewFormattedTime(_ time: TimeInterval) -> String {
        let safeTime = max(0, time)
        let minutes = Int(safeTime) / 60
        let seconds = Int(safeTime) % 60
        return String(format: "%d:%02d", minutes, seconds)
    }
}
