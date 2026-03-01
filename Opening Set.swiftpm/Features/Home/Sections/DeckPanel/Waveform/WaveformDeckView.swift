import SwiftUI

private enum WaveformOverlayStyle {
    static let zoomRulerHeightRatio: CGFloat = 0.19
    static let minimumZoomRulerHeight: CGFloat = 8
    static let maximumZoomRulerHeight: CGFloat = 16
    static let zoomAmplitudeGain: Float = 0.82
    static let overviewAmplitudeGain: Float = 0.9
    static let majorBeatLineWidth: CGFloat = 2
    static let minorBeatLineWidth: CGFloat = 1
    static let majorBeatColor = Color(red: 1, green: 0.847, blue: 0.29)
    static let majorBeatOpacity: Double = 1
    static let minorBeatColor = Color.white
    static let minorBeatOpacity: Double = 0.46
    static let majorBeatContrastUnderlayColor = Color.black.opacity(0.46)
    static let majorBeatContrastExtraWidth: CGFloat = 1.2
    static let playheadColor = Color(red: 1, green: 0.2, blue: 0.2)
}

enum WaveformBeatMarkerVisualClass: Equatable, Sendable {
    case major
    case minor
}

struct WaveformBeatMarkerLineStyle: Equatable, Sendable {
    var markerClass: WaveformBeatMarkerVisualClass
    var lineWidth: CGFloat
    var lineOpacity: Double
    var hasContrastUnderlay: Bool
}

enum WaveformBeatMarkerStyling {
    static func lineStyle(for marker: BeatGridMarker) -> WaveformBeatMarkerLineStyle {
        if marker.isDownbeat {
            return WaveformBeatMarkerLineStyle(
                markerClass: .major,
                lineWidth: WaveformOverlayStyle.majorBeatLineWidth,
                lineOpacity: WaveformOverlayStyle.majorBeatOpacity,
                hasContrastUnderlay: true
            )
        }

        return WaveformBeatMarkerLineStyle(
            markerClass: .minor,
            lineWidth: WaveformOverlayStyle.minorBeatLineWidth,
            lineOpacity: WaveformOverlayStyle.minorBeatOpacity,
            hasContrastUnderlay: false
        )
    }
}

struct WaveformDeckView: View {
    enum Presentation: Equatable {
        case full
        case zoomOnly
        case overviewOnly

        var includesZoomWindow: Bool {
            switch self {
            case .full, .zoomOnly:
                return true
            case .overviewOnly:
                return false
            }
        }

        var includesOverviewWindow: Bool {
            switch self {
            case .full, .overviewOnly:
                return true
            case .zoomOnly:
                return false
            }
        }

        var sectionTitle: String {
            switch self {
            case .full:
                return "Waveform"
            case .zoomOnly:
                return "Playing Window"
            case .overviewOnly:
                return "Track Overview"
            }
        }

        var emptyStateMessage: String {
            switch self {
            case .full:
                return "Load a track to inspect overview and beat zoom."
            case .zoomOnly:
                return "Load a track to see the waveform."
            case .overviewOnly:
                return "Load a track to inspect the full-track overview."
            }
        }

    }

    @Environment(\.homeWorkspaceLayoutProfile) private var layoutProfile

    let viewModel: WaveformDeckViewModel
    var presentation: Presentation = .full
    var showsSectionTitle: Bool = true
    var managesRenderLifecycle: Bool = true

    @State private var zoomSurfaceToken: WaveformRenderSurfaceToken?
    @State private var overviewSurfaceToken: WaveformRenderSurfaceToken?
    @State private var zoomScratchStartLocationX: CGFloat?

    private let renderCoordinator = WaveformRenderCoordinator.shared

    private var waveformColor: Color {
        switch viewModel.deckID {
        case .deckA:
            return Color(red: 0.36, green: 0.88, blue: 0.98)
        case .deckB:
            return Color(red: 0.98, green: 0.56, blue: 0.18)
        }
    }

    var body: some View {
#if DEBUG
        if SwiftUIDebugOptions.printViewChanges {
            let _ = Self._printChanges()
        }
#endif
        VStack(alignment: .leading, spacing: layoutProfile.scaled(6, minimum: 3)) {
            if showsSectionTitle {
                Text(presentation.sectionTitle)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }

            if !viewModel.hasTrack {
                emptyState(
                    message: presentation.emptyStateMessage,
                    minHeight: resolvedPlaceholderHeight(for: presentation)
                )
            } else if viewModel.isWaveformLoading, viewModel.renderSource == nil {
                loadingState(
                    minHeight: resolvedPlaceholderHeight(for: presentation),
                    showsDetailText: presentation != .zoomOnly
                )
            } else if let error = viewModel.waveformLoadError, viewModel.renderSource == nil {
                emptyState(
                    message: presentation == .zoomOnly ? "Waveform unavailable." : error,
                    minHeight: resolvedPlaceholderHeight(for: presentation)
                )
            } else {
                let focusTime = viewModel.focusTime(at: renderCoordinator.frameDate)
                let overviewWindow = viewModel.overviewWindow()
                let zoomWindow = viewModel.zoomWindow(for: focusTime)
                let selectionWindow = viewModel.overviewSelectionWindow(for: focusTime)

                waveformContent(
                    focusTime: focusTime,
                    overviewWindow: overviewWindow,
                    zoomWindow: zoomWindow,
                    selectionWindow: selectionWindow
                )
            }
        }
        .onAppear {
            registerSurfacesIfNeeded()

            guard managesRenderLifecycle else {
                return
            }

            viewModel.setWaveformVisibility(true)
            renderCoordinator.setDeckAnimating(deckID: viewModel.deckID, isAnimating: viewModel.shouldAnimate)
        }
        .onDisappear {
            zoomScratchStartLocationX = nil
            viewModel.endWaveformScratch()

            if managesRenderLifecycle {
                viewModel.setWaveformVisibility(false)
                renderCoordinator.setDeckAnimating(deckID: viewModel.deckID, isAnimating: false)
            }

            unregisterSurfaces()
        }
        .onChange(of: viewModel.shouldAnimate) { _, shouldAnimate in
            guard managesRenderLifecycle else {
                return
            }

            renderCoordinator.setDeckAnimating(deckID: viewModel.deckID, isAnimating: shouldAnimate)
        }
    }

    private func resolvedPlaceholderHeight(for presentation: Presentation) -> CGFloat {
        switch presentation {
        case .full:
            let sectionSpacing = layoutProfile.scaled(6, minimum: 3)
            let headingAllowance = layoutProfile.scaled(28, minimum: 18)
            return layoutProfile.waveformZoomHeight + layoutProfile.waveformOverviewHeight + sectionSpacing + headingAllowance
        case .zoomOnly:
            return layoutProfile.waveformZoomHeight
        case .overviewOnly:
            return layoutProfile.waveformOverviewHeight
        }
    }

    @ViewBuilder
    private func waveformContent(
        focusTime: TimeInterval,
        overviewWindow: WaveformDisplayWindow,
        zoomWindow: WaveformDisplayWindow,
        selectionWindow: WaveformDisplayWindow
    ) -> some View {
        switch presentation {
        case .full:
            VStack(alignment: .leading, spacing: layoutProfile.scaled(6, minimum: 3)) {
                Text("Playing Window")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)

                zoomLayer(for: zoomWindow)

                Text("Overview")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)

                overviewLayer(
                    overviewWindow: overviewWindow,
                    focusTime: focusTime,
                    selectionWindow: selectionWindow
                )
            }

        case .zoomOnly:
            zoomLayer(for: zoomWindow)

        case .overviewOnly:
            overviewLayer(
                overviewWindow: overviewWindow,
                focusTime: focusTime,
                selectionWindow: selectionWindow
            )
        }
    }

    private func zoomLayer(for zoomWindow: WaveformDisplayWindow) -> some View {
        ZoomWaveformLayer(
            deckID: viewModel.deckID,
            renderCoordinator: renderCoordinator,
            source: viewModel.renderSource,
            zoomWindow: zoomWindow,
            beatMarkers: viewModel.visibleBeatMarkers(in: zoomWindow),
            cuePoint: viewModel.cuePoint,
            loopState: viewModel.loopState,
            waveformColor: waveformColor,
            shouldRender: viewModel.shouldAnimate,
            height: layoutProfile.waveformZoomHeight,
            phraseLabelFontSize: layoutProfile.waveformPhraseFontSize,
            onScratchChanged: { locationX, width in
                guard width > 0 else {
                    return
                }

                guard let startLocationX = zoomScratchStartLocationX else {
                    zoomScratchStartLocationX = locationX
                    viewModel.beginWaveformScratch()
                    return
                }

                let dragDisplacement = locationX - startLocationX
                viewModel.updateWaveformScratch(
                    dragDisplacementX: dragDisplacement,
                    viewWidth: width,
                    zoomWindowDuration: zoomWindow.duration
                )
            },
            onScratchEnded: { locationX, width in
                guard width > 0 else {
                    zoomScratchStartLocationX = nil
                    viewModel.endWaveformScratch()
                    return
                }

                if let startLocationX = zoomScratchStartLocationX {
                    let dragDisplacement = locationX - startLocationX
                    viewModel.updateWaveformScratch(
                        dragDisplacementX: dragDisplacement,
                        viewWidth: width,
                        zoomWindowDuration: zoomWindow.duration
                    )
                }
                zoomScratchStartLocationX = nil
                viewModel.endWaveformScratch()
            }
        )
    }

    private func overviewLayer(
        overviewWindow: WaveformDisplayWindow,
        focusTime: TimeInterval,
        selectionWindow: WaveformDisplayWindow
    ) -> some View {
        OverviewWaveformLayer(
            deckID: viewModel.deckID,
            renderCoordinator: renderCoordinator,
            source: viewModel.renderSource,
            overviewWindow: overviewWindow,
            focusTime: focusTime,
            selectionWindow: selectionWindow,
            waveformColor: waveformColor,
            shouldRender: viewModel.shouldAnimate,
            isInteracting: viewModel.isOverviewInteracting,
            height: layoutProfile.waveformOverviewHeight,
            onInteraction: { locationX, width, isFinal in
                let time = viewModel.overviewTime(forX: locationX, width: width)
                viewModel.updateOverviewInteraction(to: time, isFinal: isFinal)
            }
        )
    }

    private func loadingState(minHeight: CGFloat, showsDetailText: Bool) -> some View {
        let message = showsDetailText ? "Preparing waveform..." : "Loading waveform..."
        let centersMessage = presentation == .zoomOnly

        return placeholderCard(message: message, minHeight: minHeight, centersMessage: centersMessage)
    }

    private func emptyState(message: String, minHeight: CGFloat) -> some View {
        let centersMessage = presentation == .zoomOnly
        return placeholderCard(message: message, minHeight: minHeight, centersMessage: centersMessage)
    }

    private func placeholderCard(message: String, minHeight: CGFloat, centersMessage: Bool) -> some View {
        let messageAlignment: Alignment = centersMessage ? .center : .leading
        let textAlignment: TextAlignment = centersMessage ? .center : .leading

        return RoundedRectangle(cornerRadius: 8)
            .fill(.quaternary.opacity(0.15))
            .frame(maxWidth: .infinity, minHeight: minHeight, maxHeight: minHeight, alignment: messageAlignment)
            .overlay(alignment: messageAlignment) {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(textAlignment)
                    .frame(maxWidth: .infinity, alignment: messageAlignment)
                    .padding(layoutProfile.scaled(10, minimum: 6))
            }
    }

    private func registerSurfacesIfNeeded() {
        if presentation.includesZoomWindow, zoomSurfaceToken == nil {
            zoomSurfaceToken = renderCoordinator.registerSurface(deckID: viewModel.deckID, role: .zoom)
        }

        if presentation.includesOverviewWindow, overviewSurfaceToken == nil {
            overviewSurfaceToken = renderCoordinator.registerSurface(deckID: viewModel.deckID, role: .overview)
        }
    }

    private func unregisterSurfaces() {
        if let zoomSurfaceToken {
            renderCoordinator.unregisterSurface(zoomSurfaceToken)
            self.zoomSurfaceToken = nil
        }

        if let overviewSurfaceToken {
            renderCoordinator.unregisterSurface(overviewSurfaceToken)
            self.overviewSurfaceToken = nil
        }
    }
}

private struct ZoomWaveformLayer: View {
    var deckID: DeckID
    var renderCoordinator: WaveformRenderCoordinator
    var source: WaveformMetalRenderSource?
    var zoomWindow: WaveformDisplayWindow
    var beatMarkers: [BeatGridMarker]
    var cuePoint: TimeInterval?
    var loopState: LoopState
    var waveformColor: Color
    var shouldRender: Bool
    var height: CGFloat
    var phraseLabelFontSize: CGFloat
    var onScratchChanged: (_ locationX: CGFloat, _ width: CGFloat) -> Void
    var onScratchEnded: (_ locationX: CGFloat, _ width: CGFloat) -> Void

    var body: some View {
        GeometryReader { geometry in
            let rulerHeight = max(
                WaveformOverlayStyle.minimumZoomRulerHeight,
                min(
                    WaveformOverlayStyle.maximumZoomRulerHeight,
                    geometry.size.height * WaveformOverlayStyle.zoomRulerHeightRatio
                )
            )
            let waveformHeight = max(0, geometry.size.height - rulerHeight)

            ZStack {
                RoundedRectangle(cornerRadius: 8)
                    .fill(.black.opacity(0.72))

                VStack(spacing: 0) {
                    Rectangle()
                        .fill(.black.opacity(0.28))
                        .frame(height: rulerHeight)

                    WaveformRenderView(
                        deckID: deckID,
                        coordinator: renderCoordinator,
                        source: source,
                        windowStartTime: zoomWindow.startTime,
                        windowDuration: zoomWindow.duration,
                        amplitudeGain: WaveformOverlayStyle.zoomAmplitudeGain,
                        color: waveformColor,
                        isActive: shouldRender
                    )
                    .frame(height: waveformHeight)
                }

                ZoomStaticOverlayView(
                    window: zoomWindow,
                    beatMarkers: beatMarkers,
                    cuePoint: cuePoint,
                    loopState: loopState,
                    phraseLabelFontSize: phraseLabelFontSize
                )

                Rectangle()
                    .fill(WaveformOverlayStyle.playheadColor.opacity(0.96))
                    .frame(width: 2.2)
                    .shadow(color: WaveformOverlayStyle.playheadColor.opacity(0.62), radius: 1.6)
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .contentShape(RoundedRectangle(cornerRadius: 8))
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        onScratchChanged(value.location.x, geometry.size.width)
                    }
                    .onEnded { value in
                        onScratchEnded(value.location.x, geometry.size.width)
                    }
            )
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .frame(height: height)
    }
}

private struct ZoomStaticOverlayView: View {
    var window: WaveformDisplayWindow
    var beatMarkers: [BeatGridMarker]
    var cuePoint: TimeInterval?
    var loopState: LoopState
    var phraseLabelFontSize: CGFloat

    var body: some View {
        Canvas { context, size in
            let height = size.height

            if let loopRange = loopState.range {
                let loopStartX = xPosition(for: loopRange.startTime, window: window, width: size.width)
                let loopEndX = xPosition(for: loopRange.endTime, window: window, width: size.width)

                if loopEndX > loopStartX {
                    let loopRect = CGRect(
                        x: loopStartX,
                        y: 0,
                        width: loopEndX - loopStartX,
                        height: height
                    )

                    context.fill(
                        Path(loopRect),
                        with: .color(.green.opacity(loopState.isEnabled ? 0.18 : 0.08))
                    )
                }

                let boundaryColor = loopState.isEnabled ? Color.green.opacity(0.82) : Color.green.opacity(0.45)
                strokeVerticalLine(at: loopStartX, height: height, color: boundaryColor, width: 1.5, in: context)
                strokeVerticalLine(at: loopEndX, height: height, color: boundaryColor, width: 1.5, in: context)
            }

            if let cuePoint {
                let cueX = xPosition(for: cuePoint, window: window, width: size.width)
                strokeVerticalLine(
                    at: cueX,
                    height: height,
                    color: .mint.opacity(0.9),
                    width: 1.2,
                    in: context
                )
            }

            for marker in beatMarkers {
                let x = xPosition(for: marker.time, window: window, width: size.width)
                let style = WaveformBeatMarkerStyling.lineStyle(for: marker)
                let lineColor: Color
                switch style.markerClass {
                case .major:
                    lineColor = WaveformOverlayStyle.majorBeatColor.opacity(style.lineOpacity)
                case .minor:
                    lineColor = WaveformOverlayStyle.minorBeatColor.opacity(style.lineOpacity)
                }

                if style.hasContrastUnderlay {
                    strokeVerticalLine(
                        at: x,
                        height: height,
                        color: WaveformOverlayStyle.majorBeatContrastUnderlayColor,
                        width: style.lineWidth + WaveformOverlayStyle.majorBeatContrastExtraWidth,
                        in: context
                    )
                }

                strokeVerticalLine(
                    at: x,
                    height: height,
                    color: lineColor,
                    width: style.lineWidth,
                    in: context
                )
            }

            let phraseLabelPlacements = WaveformPhraseLabelLayout.placements(
                markers: beatMarkers,
                window: window,
                width: size.width
            )

            for placement in phraseLabelPlacements {
                var resolvedText = context.resolve(
                    Text(placement.label)
                        .font(.system(size: phraseLabelFontSize, weight: .semibold, design: .rounded))
                )
                resolvedText.shading = .color(.white.opacity(0.86))
                context.draw(
                    resolvedText,
                    at: CGPoint(x: placement.textX, y: 2),
                    anchor: .topLeading
                )
            }
        }
        .allowsHitTesting(false)
    }

    private func xPosition(for time: TimeInterval, window: WaveformDisplayWindow, width: CGFloat) -> CGFloat {
        guard window.duration > 0 else {
            return 0
        }

        let normalized = (time - window.startTime) / window.duration
        return CGFloat(normalized) * width
    }

    private func strokeVerticalLine(
        at x: CGFloat,
        height: CGFloat,
        color: Color,
        width: CGFloat,
        in context: GraphicsContext
    ) {
        guard x.isFinite else {
            return
        }

        var path = Path()
        path.move(to: CGPoint(x: x, y: 0))
        path.addLine(to: CGPoint(x: x, y: height))
        context.stroke(path, with: .color(color), lineWidth: width)
    }
}

private struct OverviewWaveformLayer: View {
    var deckID: DeckID
    var renderCoordinator: WaveformRenderCoordinator
    var source: WaveformMetalRenderSource?
    var overviewWindow: WaveformDisplayWindow
    var focusTime: TimeInterval
    var selectionWindow: WaveformDisplayWindow
    var waveformColor: Color
    var shouldRender: Bool
    var isInteracting: Bool
    var height: CGFloat
    var onInteraction: (_ locationX: CGFloat, _ width: CGFloat, _ isFinal: Bool) -> Void

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                RoundedRectangle(cornerRadius: 8)
                    .fill(.black.opacity(0.62))

                WaveformRenderView(
                    deckID: deckID,
                    coordinator: renderCoordinator,
                    source: source,
                    windowStartTime: overviewWindow.startTime,
                    windowDuration: overviewWindow.duration,
                    amplitudeGain: WaveformOverlayStyle.overviewAmplitudeGain,
                    color: waveformColor.opacity(0.85),
                    isActive: shouldRender
                )

                OverviewDynamicOverlayView(
                    overviewWindow: overviewWindow,
                    selectionWindow: selectionWindow,
                    focusTime: focusTime,
                    isInteracting: isInteracting
                )
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .contentShape(RoundedRectangle(cornerRadius: 8))
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        onInteraction(value.location.x, geometry.size.width, false)
                    }
                    .onEnded { value in
                        onInteraction(value.location.x, geometry.size.width, true)
                    }
            )
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .frame(height: height)
    }
}

private struct OverviewDynamicOverlayView: View {
    var overviewWindow: WaveformDisplayWindow
    var selectionWindow: WaveformDisplayWindow
    var focusTime: TimeInterval
    var isInteracting: Bool

    var body: some View {
        Canvas { context, size in
            let height = size.height

            let selectionStartX = xPosition(for: selectionWindow.startTime, window: overviewWindow, width: size.width)
            let selectionEndX = xPosition(for: selectionWindow.endTime, window: overviewWindow, width: size.width)

            if selectionEndX > selectionStartX {
                let selectionRect = CGRect(
                    x: selectionStartX,
                    y: 0,
                    width: selectionEndX - selectionStartX,
                    height: height
                )

                context.fill(
                    Path(selectionRect),
                    with: .color((isInteracting ? Color.yellow : Color.white).opacity(isInteracting ? 0.23 : 0.16))
                )

                context.stroke(
                    Path(selectionRect),
                    with: .color((isInteracting ? Color.yellow : Color.white).opacity(0.75)),
                    lineWidth: 1
                )
            }

            let focusX = xPosition(for: focusTime, window: overviewWindow, width: size.width)
            strokeVerticalLine(
                at: focusX,
                height: height,
                color: (isInteracting ? Color.yellow : Color.white).opacity(0.92),
                width: 1.4,
                in: context
            )
        }
        .allowsHitTesting(false)
    }
}

private func xPosition(for time: TimeInterval, window: WaveformDisplayWindow, width: CGFloat) -> CGFloat {
    guard window.duration > 0 else {
        return 0
    }

    let normalized = (time - window.startTime) / window.duration
    return CGFloat(normalized) * width
}

private func strokeVerticalLine(
    at x: CGFloat,
    height: CGFloat,
    color: Color,
    width: CGFloat,
    in context: GraphicsContext
) {
    guard x.isFinite else {
        return
    }

    var path = Path()
    path.move(to: CGPoint(x: x, y: 0))
    path.addLine(to: CGPoint(x: x, y: height))
    context.stroke(path, with: .color(color), lineWidth: width)
}

#Preview("Waveform Deck - Idle") {
    WaveformDeckView(viewModel: .previewIdle(deckID: .deckA))
        .padding()
        .background(Color(red: 0.08, green: 0.08, blue: 0.1))
}

#Preview("Waveform Deck - Zoom Only") {
    WaveformDeckView(
        viewModel: .previewPlaying(deckID: .deckA),
        presentation: .zoomOnly,
        showsSectionTitle: false
    )
    .padding()
    .background(Color(red: 0.08, green: 0.08, blue: 0.1))
}

#Preview("Waveform Deck - Overview Only") {
    WaveformDeckView(
        viewModel: .previewPlaying(deckID: .deckB),
        presentation: .overviewOnly
    )
    .padding()
    .background(Color(red: 0.08, green: 0.08, blue: 0.1))
}

#Preview("Waveform Deck - Playing") {
    WaveformDeckView(viewModel: .previewPlaying(deckID: .deckB))
        .padding()
        .background(Color(red: 0.08, green: 0.08, blue: 0.1))
}

#Preview("Waveform Deck - Jump Interaction") {
    WaveformDeckView(viewModel: .previewJumpInteracting(deckID: .deckA))
        .padding()
        .background(Color(red: 0.08, green: 0.08, blue: 0.1))
}

#Preview("Waveform Deck - Scratch Interaction") {
    WaveformDeckView(
        viewModel: .previewWaveformScratching(deckID: .deckB),
        presentation: .zoomOnly,
        showsSectionTitle: false
    )
    .padding()
    .background(Color(red: 0.08, green: 0.08, blue: 0.1))
}
