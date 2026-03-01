import SwiftUI

struct DeckPanelView: View {
    @Environment(\.homeWorkspaceLayoutProfile) private var layoutProfile

    let viewModel: DeckPanelViewModel
    let bundledSources: [BundledTrackSource]
    var showsAdvancedInfoControl: Bool = true
    var embeddedInController: Bool = false

    @State private var isAdvancedInfoPresented = false

    var body: some View {
#if DEBUG
        if SwiftUIDebugOptions.printViewChanges {
            let _ = Self._printChanges()
        }
#endif
        let trackLoadState = viewModel.trackLoadState
        let trackAnalysisState = viewModel.trackAnalysisState
        let trackAnalysis = trackAnalysisState.resolvedAnalysis
        let waveformTiming = viewModel.waveformTimingState
        let accentColor = DJTheme.accent(for: viewModel.deckID)
        let isTrackLoaded = viewModel.loadedTrack != nil
        let playbackStatus = viewModel.transportViewModel.playbackStatus

        VStack(alignment: .leading, spacing: layoutProfile.deckPanelVerticalSpacing) {
            deckHeader(
                accentColor: accentColor,
                trackLoadState: trackLoadState,
                trackAnalysisState: trackAnalysisState
            )

            if let failureMessage = trackLoadState.failureMessage {
                statusBanner(message: failureMessage, icon: "exclamationmark.triangle.fill", tint: .red)
            }

            if let failureMessage = trackAnalysisState.failureMessage {
                statusBanner(message: failureMessage, icon: "exclamationmark.triangle.fill", tint: .red)
            }

            WaveformDeckView(
                viewModel: viewModel.waveformViewModel,
                presentation: .overviewOnly,
                showsSectionTitle: !layoutProfile.isCompact
            )

            jogAndTempoCluster(
                accentColor: accentColor,
                isTrackLoaded: isTrackLoaded
            )
                .frame(maxHeight: .infinity, alignment: .center)

            bottomDeckControls(
                accentColor: accentColor,
                isTrackLoaded: isTrackLoaded,
                playbackStatus: playbackStatus
            )
        }
        .frame(
            maxWidth: .infinity,
            maxHeight: embeddedInController ? .infinity : nil,
            alignment: .topLeading
        )
        .padding(embeddedInController ? layoutProfile.deckPanelPadding : 12)
        .background {
            if !embeddedInController {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(DJTheme.panelGradient(for: viewModel.deckID))
            }
        }
        .overlay {
            if !embeddedInController {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(accentColor.opacity(0.45), lineWidth: 1)
            }
        }
        .sheet(isPresented: $isAdvancedInfoPresented) {
            advancedInfoSheet(
                trackAnalysisState: trackAnalysisState,
                trackAnalysis: trackAnalysis,
                waveformTiming: waveformTiming,
                accentColor: accentColor
            )
        }
    }

    private func deckHeader(
        accentColor: Color,
        trackLoadState: DeckTrackLoadState,
        trackAnalysisState: DeckTrackAnalysisState
    ) -> some View {
        VStack(alignment: .leading, spacing: layoutProfile.scaled(4, minimum: 2)) {
            HStack(alignment: .firstTextBaseline, spacing: layoutProfile.scaled(10, minimum: 6)) {
                Text(viewModel.deckID.title)
                    .font(layoutProfile.isCompact ? .subheadline.weight(.semibold) : .headline.weight(.semibold))

                playbackStatusBadge(accentColor: accentColor)

                Spacer(minLength: 0)

                HStack(alignment: .center, spacing: layoutProfile.scaled(8, minimum: 4)) {
                    bpmStatusIndicator(
                        accentColor: accentColor,
                        trackLoadState: trackLoadState,
                        trackAnalysisState: trackAnalysisState
                    )

                    VStack(alignment: .trailing, spacing: layoutProfile.scaled(2, minimum: 1)) {
                        Text(formattedBPM(viewModel.effectiveBPM) + " BPM")
                            .font(layoutProfile.isCompact ? .caption.monospacedDigit().weight(.semibold) : .subheadline.monospacedDigit().weight(.semibold))

                        Text(tempoDetailText(
                            originalBPM: viewModel.originalBPM,
                            tempoDeltaPercent: viewModel.tempoDeltaPercent
                        ))
                            .font(.caption2.monospacedDigit().weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                }
            }

            HStack(spacing: layoutProfile.scaled(8, minimum: 5)) {
                DJTrackLoadMenuButton(
                    bundledSources: bundledSources,
                    accentColor: accentColor,
                    isEnabled: !trackLoadState.isLoading,
                    onSelectBundled: viewModel.loadBundledTrack(_:),
                    onSelectLocal: viewModel.loadLocalTrack,
                    isCompact: true
                )
                .homeWorkspaceGuidanceAnchor(.trackLoadButton(deckID: viewModel.deckID))

                Text(viewModel.loadedTrack?.title ?? "No track loaded")
                    .font(layoutProfile.isCompact ? .caption.weight(.semibold) : .subheadline.weight(.medium))
                    .lineLimit(1)
            }

            Text("Source: \(formattedSource(viewModel.loadedTrack?.source))")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func bpmStatusIndicator(
        accentColor: Color,
        trackLoadState: DeckTrackLoadState,
        trackAnalysisState: DeckTrackAnalysisState
    ) -> some View {
        let status = bpmStatus(
            accentColor: accentColor,
            trackLoadState: trackLoadState,
            trackAnalysisState: trackAnalysisState
        )

        if let status {
            HStack(spacing: layoutProfile.scaled(4, minimum: 2)) {
                if status.showsSpinner {
                    ProgressView()
                        .controlSize(.mini)
                        .tint(status.tint)
                } else {
                    Image(systemName: status.icon)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(status.tint)
                }

                Text(status.message)
                    .font(.caption2.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .foregroundStyle(status.tint)
            }
            .homeWorkspaceGuidanceAnchor(.bpmStatus(deckID: viewModel.deckID))
        }
    }

    private func bpmStatus(
        accentColor: Color,
        trackLoadState: DeckTrackLoadState,
        trackAnalysisState: DeckTrackAnalysisState
    ) -> (message: String, icon: String, tint: Color, showsSpinner: Bool)? {
        if trackLoadState.isLoading {
            return ("Loading Track", "arrow.down.circle", accentColor, true)
        }

        if trackAnalysisState.isAnalyzing {
            return ("Analyzing BPM", "waveform.badge.magnifyingglass", accentColor, true)
        }

        return nil
    }

    private func playbackStatusBadge(accentColor: Color) -> some View {
        let status = viewModel.transportViewModel.playbackStatus

        return Text(status.rawValue.uppercased())
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, layoutProfile.scaled(8, minimum: 6))
            .padding(.vertical, layoutProfile.scaled(4, minimum: 3))
            .foregroundStyle(Color.black.opacity(0.8))
            .background(
                Capsule(style: .continuous)
                    .fill(status == .playing ? accentColor : Color.white.opacity(0.55))
            )
    }

    private func bottomDeckControls(
        accentColor: Color,
        isTrackLoaded: Bool,
        playbackStatus: DeckPlaybackStatus
    ) -> some View {
        ViewThatFits(in: .horizontal) {
            compactHorizontalDeckControls(
                accentColor: accentColor,
                isTrackLoaded: isTrackLoaded,
                playbackStatus: playbackStatus
            )

            VStack(alignment: .leading, spacing: layoutProfile.scaled(8, minimum: 5)) {
                DJDeckTransportControls(
                    deckID: viewModel.deckID,
                    isTrackLoaded: isTrackLoaded,
                    isPlaying: playbackStatus == .playing,
                    accentColor: accentColor,
                    onTogglePlayback: viewModel.togglePlayback,
                    onCue: viewModel.cue
                )

                HStack {
                    Spacer(minLength: 0)
                    if showsAdvancedInfoControl {
                        advancedInfoButton
                    }
                }
            }
        }
    }

    private func compactHorizontalDeckControls(
        accentColor: Color,
        isTrackLoaded: Bool,
        playbackStatus: DeckPlaybackStatus
    ) -> some View {
        HStack(spacing: layoutProfile.scaled(10, minimum: 6)) {
            DJDeckTransportControls(
                deckID: viewModel.deckID,
                isTrackLoaded: isTrackLoaded,
                isPlaying: playbackStatus == .playing,
                accentColor: accentColor,
                onTogglePlayback: viewModel.togglePlayback,
                onCue: viewModel.cue
            )

            Spacer(minLength: 0)

            if showsAdvancedInfoControl {
                advancedInfoButton
            }
        }
    }

    private var advancedInfoButton: some View {
        Button {
            isAdvancedInfoPresented = true
        } label: {
            Label(layoutProfile.isCompact ? "Advanced info" : "Advanced info", systemImage: "slider.horizontal.3")
                .font(.caption.weight(.semibold))
                .lineLimit(1)
                .padding(.horizontal, layoutProfile.scaled(9, minimum: 6))
                .frame(height: DJControlButtonMetrics.utilityButtonHeight(scale: layoutProfile.controlScale))
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.white.opacity(0.72))
        .background(
            RoundedRectangle(cornerRadius: DJControlButtonMetrics.regularCornerRadius, style: .continuous)
                .fill(Color.white.opacity(0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: DJControlButtonMetrics.regularCornerRadius, style: .continuous)
                .stroke(Color.white.opacity(0.18), lineWidth: 1)
        )
    }

    private func statusBanner(message: String, icon: String, tint: Color) -> some View {
        HStack(spacing: layoutProfile.scaled(8, minimum: 4)) {
            Image(systemName: icon)
                .font(.caption.weight(.semibold))
            Text(message)
                .font(.caption)
                .lineLimit(layoutProfile.isCompact ? 1 : 2)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, layoutProfile.scaled(10, minimum: 6))
        .padding(.vertical, layoutProfile.scaled(6, minimum: 4))
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(tint.opacity(0.12))
        )
    }

    private func jogAndTempoCluster(
        accentColor: Color,
        isTrackLoaded: Bool
    ) -> some View {
        GeometryReader { geometry in
            let sliderWidth = layoutProfile.tempoSliderWidth
            let spacing = layoutProfile.tempoSliderJogSpacing
            let jogWheelDiameter = resolvedJogWheelDiameter(
                clusterSize: geometry.size,
                sliderWidth: sliderWidth,
                spacing: spacing
            )

            HStack(spacing: spacing) {
                DJJogWheelControl(
                    deckID: viewModel.deckID,
                    isEnabled: isTrackLoaded,
                    isProminent: viewModel.isProminent,
                    transportCurrentTime: viewModel.transportViewModel.currentTime,
                    transportPlaybackRate: viewModel.transportViewModel.playbackRate,
                    isTransportAdvancing: viewModel.transportViewModel.isTransportAdvancing,
                    isScratchAudible: viewModel.transportViewModel.isScratching,
                    currentTimeText: formattedTime(viewModel.transportViewModel.currentTime),
                    onScratchBegan: viewModel.beginJogScratch,
                    onScratchChanged: viewModel.updateJogScratch(_:),
                    onScratchEnded: viewModel.endJogScratch,
                    diameter: jogWheelDiameter
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)

                tempoControlColumn(
                    accentColor: accentColor,
                    isTrackLoaded: isTrackLoaded
                )
                    .frame(width: sliderWidth)
                    .frame(maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func tempoControlColumn(
        accentColor: Color,
        isTrackLoaded: Bool
    ) -> some View {
        VStack(spacing: layoutProfile.scaled(8, minimum: 5)) {
            DJDeckSyncButton(
                accentColor: accentColor,
                isSynced: viewModel.isSynced,
                action: viewModel.sync
            )
            .homeWorkspaceGuidanceAnchor(.syncButton(deckID: viewModel.deckID))
            .disabled(!(isTrackLoaded && viewModel.isSyncEnabled))

            tempoSlider(isTrackLoaded: isTrackLoaded)
                .frame(maxHeight: .infinity)
        }
    }

    private func tempoSlider(isTrackLoaded: Bool) -> some View {
        DJDeckTempoSlider(
            value: Binding(
                get: { viewModel.transportViewModel.tempoAdjustment },
                set: { value in
                    viewModel.setTempoAdjustment(value)
                }
            ),
            deckID: viewModel.deckID,
            isEnabled: isTrackLoaded,
            maxPercent: DeckTransportState.maximumTempoAdjustmentPercent * 100
        )
        .homeWorkspaceGuidanceAnchor(.tempoSlider(deckID: viewModel.deckID))
    }

    private func resolvedJogWheelDiameter(
        clusterSize: CGSize,
        sliderWidth: CGFloat,
        spacing: CGFloat
    ) -> CGFloat {
        let availableWidth = max(1, clusterSize.width - sliderWidth - spacing)
        let availableHeight = max(1, clusterSize.height)
        return min(availableWidth, availableHeight)
    }

    private func advancedInfoSheet(
        trackAnalysisState: DeckTrackAnalysisState,
        trackAnalysis: TrackTimingAnalysis?,
        waveformTiming: DeckWaveformTimingState?,
        accentColor: Color
    ) -> some View {
        NavigationStack {
            List {
                diagnosticRow(title: "Track BPM (Metadata/Hint)", value: formattedBPM(viewModel.loadedTrack?.bpm))
                diagnosticRow(title: "Analyzed BPM (Grid)", value: formattedBPM(trackAnalysis?.bpm))
                diagnosticRow(title: "Beat Markers", value: formattedBeatMarkerCount(trackAnalysis?.beatMarkers.count))
                diagnosticRow(title: "First Beat Offset", value: formattedOffset(waveformTiming?.firstBeatOffset))
                diagnosticRow(title: "Grid Phase Offset", value: formattedOffset(waveformTiming?.beatGridPhaseOffset))
                diagnosticRow(title: "Timing Confidence", value: formattedConfidence(waveformTiming?.tempoConfidence))
                diagnosticRow(title: "Timing Method", value: formattedTimingMethod(waveformTiming?.analysisMethod))
                diagnosticRow(title: "Analysis Source", value: formattedAnalysisSource(trackAnalysisState))
            }
            .navigationTitle("\(viewModel.deckID.title) Advanced info")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        isAdvancedInfoPresented = false
                    }
                    .tint(accentColor)
                }
            }
        }
    }

    private func diagnosticRow(title: String, value: String) -> some View {
        HStack(spacing: 12) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)

            Spacer(minLength: 0)

            Text(value)
                .font(.caption.monospacedDigit().weight(.semibold))
        }
    }
}

private func formattedBPM(_ bpm: Double?) -> String {
    guard let bpm else {
        return "--"
    }
    return bpm.formatted(.number.precision(.fractionLength(1)))
}

private func tempoDetailText(
    originalBPM: Double?,
    tempoDeltaPercent: Double?
) -> String {
    let originalText = "Orig \(formattedBPM(originalBPM)) BPM"
    guard let formattedDelta = formattedSignedTempoPercent(tempoDeltaPercent) else {
        return originalText
    }

    return "\(formattedDelta) | \(originalText)"
}

private func formattedSignedTempoPercent(_ deltaPercent: Double?) -> String? {
    guard let deltaPercent, deltaPercent.isFinite else {
        return nil
    }

    let rounded = (deltaPercent * 10).rounded() / 10
    guard rounded != 0 else {
        return nil
    }

    let absoluteValue = abs(rounded).formatted(.number.precision(.fractionLength(1)))
    let sign = rounded >= 0 ? "+" : "-"
    return "\(sign)\(absoluteValue)%"
}

private func formattedTime(_ time: TimeInterval) -> String {
    let safeTime = max(0, time)
    let minutes = Int(safeTime) / 60
    let seconds = Int(safeTime) % 60
    return String(format: "%d:%02d", minutes, seconds)
}

private func formattedBeatMarkerCount(_ count: Int?) -> String {
    guard let count else {
        return "--"
    }

    return count.formatted()
}

private func formattedOffset(_ offset: TimeInterval?) -> String {
    guard let offset else {
        return "--"
    }

    return offset.formatted(.number.precision(.fractionLength(2)))
}

private func formattedConfidence(_ confidence: Double?) -> String {
    guard let confidence else {
        return "--"
    }

    return confidence.formatted(.percent.precision(.fractionLength(0)))
}

private func formattedTimingMethod(_ method: TrackTimingAnalysisMethod?) -> String {
    guard let method else {
        return "--"
    }

    switch method {
    case .audioDetected:
        return "Audio"
    case .metadataFallback:
        return "Metadata Fallback"
    }
}

private func formattedAnalysisSource(_ state: DeckTrackAnalysisState) -> String {
    switch state {
    case .idle:
        return "--"
    case .analyzing:
        return "Pending"
    case .ready(_, let source):
        switch source {
        case .computed:
            return "Computed"
        case .cache:
            return "Cache"
        }
    case .failed:
        return "Failed"
    }
}

private func formattedSource(_ source: TrackSource?) -> String {
    guard let source else {
        return "--"
    }

    switch source.kind {
    case .bundledSample:
        return "Bundled Sample"
    case .localLibrary:
        return "Local File"
    }
}

#Preview("Deck Panel - Unloaded") {
    let homeFeatureContainer = HomeFeatureContainer.fixture(.loadTracksLocked)
    let deckViewModel = homeFeatureContainer.deckViewModels.first ?? DeckPanelViewModel(
        deckRuntimeState: HomeDeckRuntimeState(
            deckID: .deckA,
            deckState: DeckState(deckID: .deckA),
            channelState: .neutral,
            crossfader: 0,
            isSyncEnabled: false,
            isSynced: false
        ),
        trackPipelineState: .idle(deckID: .deckA),
        waveformDataAnalyzer: FixtureWaveformDataService(),
        onSeekToTime: { _ in }
    )

    return DeckPanelView(
        viewModel: deckViewModel,
        bundledSources: homeFeatureContainer.bundledTrackSources
    )
}

#Preview("Deck Panel - Playing") {
    let homeFeatureContainer = HomeFeatureContainer.fixture(.beatmatchReady)
    let deckViewModel = homeFeatureContainer.deckViewModels.first ?? DeckPanelViewModel(
        deckRuntimeState: HomeDeckRuntimeState(
            deckID: .deckA,
            deckState: DeckState(
                deckID: .deckA,
                loadedTrack: LessonFixtures.sampleTrackA,
                transport: DeckTransportState(
                    playbackStatus: .playing,
                    currentTime: 42,
                    cuePoint: 0,
                    bpm: 124
                )
            ),
            channelState: .neutral,
            crossfader: 0,
            isSyncEnabled: true,
            isSynced: true
        ),
        trackPipelineState: .idle(deckID: .deckA),
        waveformDataAnalyzer: FixtureWaveformDataService(),
        onSeekToTime: { _ in }
    )

    return DeckPanelView(
        viewModel: deckViewModel,
        bundledSources: homeFeatureContainer.bundledTrackSources
    )
}

#Preview("Deck Panel - Paused but Audible") {
    let homeFeatureContainer = HomeFeatureContainer.fixture(.beatmatchReady)
    let deckViewModel = DeckPanelViewModel(
        deckRuntimeState: HomeDeckRuntimeState(
            deckID: .deckA,
            deckState: DeckState(
                deckID: .deckA,
                loadedTrack: LessonFixtures.sampleTrackA,
                transport: DeckTransportState(
                    playbackStatus: .paused,
                    currentTime: 32,
                    cuePoint: 0,
                    bpm: 124
                )
            ),
            channelState: MixerChannelState(level: 0.84, lowEQ: 0.5, midEQ: 0.5, highEQ: 0.5),
            crossfader: 0,
            isSyncEnabled: true,
            isSynced: true
        ),
        trackPipelineState: .idle(deckID: .deckA),
        waveformDataAnalyzer: FixtureWaveformDataService(),
        onSeekToTime: { _ in }
    )

    return DeckPanelView(
        viewModel: deckViewModel,
        bundledSources: homeFeatureContainer.bundledTrackSources
    )
}

#Preview("Deck Panel - Loaded but Inaudible") {
    let homeFeatureContainer = HomeFeatureContainer.fixture(.beatmatchReady)
    let deckViewModel = DeckPanelViewModel(
        deckRuntimeState: HomeDeckRuntimeState(
            deckID: .deckA,
            deckState: DeckState(
                deckID: .deckA,
                loadedTrack: LessonFixtures.sampleTrackA,
                transport: DeckTransportState(
                    playbackStatus: .paused,
                    currentTime: 26,
                    cuePoint: 0,
                    bpm: 124
                )
            ),
            channelState: MixerChannelState(level: 1, lowEQ: 0.5, midEQ: 0.5, highEQ: 0.5),
            crossfader: 1,
            isSyncEnabled: false,
            isSynced: false
        ),
        trackPipelineState: .idle(deckID: .deckA),
        waveformDataAnalyzer: FixtureWaveformDataService(),
        onSeekToTime: { _ in }
    )

    return DeckPanelView(
        viewModel: deckViewModel,
        bundledSources: homeFeatureContainer.bundledTrackSources
    )
}

#Preview("Deck Panel - Error") {
    let homeFeatureContainer = HomeFeatureContainer.fixture(
        .loadTracksLocked,
        deckTrackLoadStateByDeckID: [.deckA: .failed(message: "Could not read selected file")]
    )
    let deckViewModel = homeFeatureContainer.deckViewModels.first ?? DeckPanelViewModel(
        deckRuntimeState: HomeDeckRuntimeState(
            deckID: .deckA,
            deckState: DeckState(deckID: .deckA),
            channelState: .neutral,
            crossfader: 0,
            isSyncEnabled: false,
            isSynced: false
        ),
        trackPipelineState: HomeDeckTrackPipelineState(
            deckID: .deckA,
            trackLoadState: .failed(message: "Could not read selected file"),
            trackAnalysisState: .idle
        ),
        waveformDataAnalyzer: FixtureWaveformDataService(),
        onSeekToTime: { _ in }
    )

    return DeckPanelView(
        viewModel: deckViewModel,
        bundledSources: homeFeatureContainer.bundledTrackSources
    )
}

#Preview("Deck Panel - Compact iPad Lane") {
    let homeFeatureContainer = HomeFeatureContainer.fixture(.beatmatchReady)
    let deckViewModel = homeFeatureContainer.deckViewModels.first ?? DeckPanelViewModel(
        deckRuntimeState: HomeDeckRuntimeState(
            deckID: .deckA,
            deckState: DeckState(deckID: .deckA),
            channelState: .neutral,
            crossfader: 0,
            isSyncEnabled: true,
            isSynced: false
        ),
        trackPipelineState: .idle(deckID: .deckA),
        waveformDataAnalyzer: FixtureWaveformDataService(),
        onSeekToTime: { _ in }
    )

    return DeckPanelView(
        viewModel: deckViewModel,
        bundledSources: homeFeatureContainer.bundledTrackSources,
        embeddedInController: true
    )
    .frame(width: 210, height: 210)
    .environment(\.homeWorkspaceLayoutProfile, HomeWorkspaceLayoutProfile(size: CGSize(width: 1024, height: 768)))
    .background(Color.black)
}
