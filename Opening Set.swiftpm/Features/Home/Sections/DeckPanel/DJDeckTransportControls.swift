import SwiftUI

struct DJDeckTransportControls: View {
    @Environment(\.homeWorkspaceLayoutProfile) private var layoutProfile

    let deckID: DeckID
    let isTrackLoaded: Bool
    let isPlaying: Bool
    let accentColor: Color
    let onTogglePlayback: () -> Void
    let onCue: () -> Void

    var body: some View {
        HStack(spacing: layoutProfile.scaled(10, minimum: 6)) {
            DJTransportPadButton(
                title: isPlaying ? "Pause" : "Play",
                symbol: isPlaying ? "pause.fill" : "play.fill",
                accentColor: accentColor,
                isPrimary: true,
                isEnabled: isTrackLoaded,
                action: onTogglePlayback
            )
            .homeWorkspaceGuidanceAnchor(.playButton(deckID: deckID))

            DJTransportPadButton(
                title: "Cue",
                symbol: "backward.end.fill",
                accentColor: accentColor,
                isPrimary: false,
                isEnabled: isTrackLoaded,
                action: onCue
            )
        }
    }
}

struct DJTrackLoadMenuButton: View {
    @Environment(\.homeWorkspaceLayoutProfile) private var layoutProfile

    let bundledSources: [BundledTrackSource]
    let accentColor: Color
    let isEnabled: Bool
    let onSelectBundled: (BundledTrackSource) -> Void
    let onSelectLocal: () -> Void
    var isCompact: Bool = false

    var body: some View {
        Menu {
            Section("Bundled Samples") {
                if bundledSources.isEmpty {
                    Text("No bundled samples available")
                } else {
                    ForEach(bundledSources) { source in
                        Button {
                            onSelectBundled(source)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(source.title)
                                Text(source.artist)
                                    .font(.caption)
                            }
                        }
                    }
                }
            }

            Divider()

            Button {
                onSelectLocal()
            } label: {
                Label("Choose Local File...", systemImage: "music.note.list")
            }
        } label: {
            if isCompact {
                HStack(spacing: layoutProfile.scaled(5, minimum: 3)) {
                    Image(systemName: "square.and.arrow.down")
                        .font(.caption.weight(.semibold))
                    Text("Load Track")
                        .font(.caption2.weight(.semibold))
                }
                .padding(.horizontal, layoutProfile.scaled(9, minimum: 6))
                .frame(height: DJControlButtonMetrics.compactLoadButtonHeight(scale: layoutProfile.controlScale))
            } else {
                VStack(spacing: 3) {
                    Image(systemName: "square.and.arrow.down")
                        .font(.body.weight(.semibold))
                    Text("Load Track")
                        .font(.caption2.weight(.semibold))
                }
                .frame(
                    width: DJControlButtonMetrics.loadButtonSize(scale: layoutProfile.controlScale).width,
                    height: DJControlButtonMetrics.loadButtonSize(scale: layoutProfile.controlScale).height
                )
            }
        }
        .buttonStyle(
            DJControlButtonStyle(
                accentColor: accentColor,
                role: .utility,
                cornerRadius: isCompact
                    ? DJControlButtonMetrics.compactCornerRadius
                    : DJControlButtonMetrics.regularCornerRadius
            )
        )
        .disabled(!isEnabled)
    }
}

private struct DJTransportPadButton: View {
    @Environment(\.homeWorkspaceLayoutProfile) private var layoutProfile

    let title: String
    let symbol: String
    let accentColor: Color
    let isPrimary: Bool
    let isEnabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: symbol)
                    .font(.body.weight(.semibold))
                Text(title)
                    .font(.caption2.weight(.semibold))
            }
            .frame(
                width: DJControlButtonMetrics.transportPadSize(scale: layoutProfile.controlScale).width,
                height: DJControlButtonMetrics.transportPadSize(scale: layoutProfile.controlScale).height
            )
        }
        .buttonStyle(
            DJControlButtonStyle(
                accentColor: accentColor,
                role: isPrimary ? .primary : .secondary
            )
        )
        .disabled(!isEnabled)
    }
}

#Preview("Deck Transport Controls") {
    DJDeckTransportControls(
        deckID: .deckA,
        isTrackLoaded: true,
        isPlaying: true,
        accentColor: DJTheme.accent(for: .deckA),
        onTogglePlayback: {},
        onCue: {}
    )
    .padding()
    .background(Color.black.opacity(0.9))
}

#Preview("Deck Transport Controls - Loading") {
    DJDeckTransportControls(
        deckID: .deckB,
        isTrackLoaded: false,
        isPlaying: false,
        accentColor: DJTheme.accent(for: .deckB),
        onTogglePlayback: {},
        onCue: {}
    )
    .padding()
    .background(Color.black.opacity(0.9))
}

#Preview("Load Track Button") {
    DJTrackLoadMenuButton(
        bundledSources: DefaultBundledTrackCatalog.defaultSources,
        accentColor: DJTheme.accent(for: .deckA),
        isEnabled: true,
        onSelectBundled: { _ in },
        onSelectLocal: {}
    )
    .padding()
    .background(Color.black.opacity(0.9))
}

#Preview("Load Track Button - Compact") {
    DJTrackLoadMenuButton(
        bundledSources: DefaultBundledTrackCatalog.defaultSources,
        accentColor: DJTheme.accent(for: .deckA),
        isEnabled: true,
        onSelectBundled: { _ in },
        onSelectLocal: {},
        isCompact: true
    )
    .padding()
    .background(Color.black.opacity(0.9))
}

#Preview("Load Track Button - Disabled") {
    DJTrackLoadMenuButton(
        bundledSources: DefaultBundledTrackCatalog.defaultSources,
        accentColor: DJTheme.accent(for: .deckB),
        isEnabled: false,
        onSelectBundled: { _ in },
        onSelectLocal: {}
    )
    .padding()
    .background(Color.black.opacity(0.9))
}
