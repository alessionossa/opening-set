import SwiftUI

struct MixerSection: View {
    @Environment(\.homeWorkspaceLayoutProfile) private var layoutProfile

    let viewModel: MixerPanelViewModel
    var embeddedInController: Bool = false

    private let deckEQOrder: [MixerEQBand] = [.high, .mid, .low]

    var body: some View {
#if DEBUG
        if SwiftUIDebugOptions.printViewChanges {
            let _ = Self._printChanges()
        }
#endif
        VStack(alignment: .leading, spacing: layoutProfile.scaled(14, minimum: 8)) {
            Text("Mixer")
                .font(layoutProfile.isCompact ? .subheadline.weight(.semibold) : .headline.weight(.semibold))

            HStack(alignment: .top, spacing: layoutProfile.scaled(14, minimum: 8)) {
                mixerChannelColumn(deckID: .deckA)

                Rectangle()
                    .fill(Color.white.opacity(0.14))
                    .frame(width: 1)
                    .padding(.vertical, layoutProfile.scaled(2, minimum: 1))

                mixerChannelColumn(deckID: .deckB)
            }
            .frame(maxHeight: .infinity, alignment: .top)

            DJCrossfaderControl(value: crossfaderBinding)
                .homeWorkspaceGuidanceAnchor(.crossfader)
        }
        .padding(embeddedInController ? layoutProfile.scaled(10, minimum: 6) : 12)
        .background {
            if !embeddedInController {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.black.opacity(0.88))
            }
        }
        .overlay {
            if !embeddedInController {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(Color.white.opacity(0.12), lineWidth: 1)
            }
        }
        .frame(
            maxHeight: embeddedInController ? .infinity : nil,
            alignment: .top
        )
    }

    private var crossfaderBinding: Binding<Double> {
        Binding(
            get: { viewModel.mixerState.crossfader },
            set: { value in
                viewModel.setCrossfader(value)
            }
        )
    }

    private func mixerChannelColumn(deckID: DeckID) -> some View {
        VStack(spacing: layoutProfile.scaled(8, minimum: 4)) {
            Text(deckID.title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(DJTheme.accent(for: deckID))

            VStack(spacing: layoutProfile.scaled(12, minimum: 6)) {
                VStack(spacing: layoutProfile.scaled(10, minimum: 5)) {
                    ForEach(deckEQOrder, id: \.self) { band in
                        DJRotaryEQKnob(
                            band: band,
                            value: eqBinding(for: band, on: deckID),
                            accentColor: DJTheme.accent(for: deckID),
                            isEnabled: true,
                            knobSize: layoutProfile.mixerEQKnobSize,
                            showsBandLabel: true,
                            showsNumericValue: false
                        )
                        .homeWorkspaceGuidanceAnchor(.eqKnob(deckID: deckID, band: band))
                    }
                }

                Text("LEVEL")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)

                DJChannelLevelFader(
                    value: levelBinding(for: deckID),
                    accentColor: DJTheme.accent(for: deckID),
                    isEnabled: true,
                    accessibilityLabel: "\(deckID.title) level"
                )
                .frame(width: layoutProfile.mixerLevelFaderSize.width)
                .frame(minHeight: layoutProfile.mixerLevelFaderSize.height, maxHeight: .infinity)
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func levelBinding(for deckID: DeckID) -> Binding<Double> {
        Binding(
            get: {
                viewModel.mixerState.channelState(for: deckID).level
            },
            set: { value in
                viewModel.setLevel(value, on: deckID)
            }
        )
    }

    private func eqBinding(for band: MixerEQBand, on deckID: DeckID) -> Binding<Double> {
        Binding(
            get: {
                viewModel.mixerState.channelState(for: deckID).eqValue(for: band)
            },
            set: { value in
                viewModel.setEQ(value, band: band, on: deckID)
            }
        )
    }
}

#Preview("Mixer Section") {
    MixerSection(
        viewModel: MixerPanelViewModel(
            mixerState: MixerState(
                crossfader: 0.35,
                channelA: MixerChannelState(level: 0.82, lowEQ: 0.42, midEQ: 0.52, highEQ: 0.61),
                channelB: MixerChannelState(level: 0.95, lowEQ: 0.54, midEQ: 0.6, highEQ: 0.7)
            )
        ),
        embeddedInController: false
    )
}

#Preview("Mixer Section - Compact Landscape") {
    MixerSection(
        viewModel: MixerPanelViewModel(
            mixerState: MixerState(
                crossfader: 0.1,
                channelA: MixerChannelState(level: 0.7, lowEQ: 0.4, midEQ: 0.55, highEQ: 0.6),
                channelB: MixerChannelState(level: 0.92, lowEQ: 0.58, midEQ: 0.63, highEQ: 0.71)
            )
        ),
        embeddedInController: true
    )
    .frame(width: 190, height: 220)
    .environment(\.homeWorkspaceLayoutProfile, HomeWorkspaceLayoutProfile(size: CGSize(width: 1024, height: 768)))
    .background(Color.black)
}
