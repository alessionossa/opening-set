import SwiftUI

struct DJDeckSyncButton: View {
    @Environment(\.homeWorkspaceLayoutProfile) private var layoutProfile

    let accentColor: Color
    let isSynced: Bool
    let action: () -> Void

    private var horizontalPadding: CGFloat {
        layoutProfile.isCompact
            ? layoutProfile.scaled(4, minimum: 3)
            : layoutProfile.scaled(8, minimum: 6)
    }

    var body: some View {
        Button(action: action) {
            Text("SYNC")
                .font(.caption2.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .allowsTightening(true)
                .padding(.horizontal, horizontalPadding)
                .padding(.vertical, layoutProfile.scaled(6, minimum: 4))
        }
        .frame(maxWidth: .infinity)
        .frame(height: DJControlButtonMetrics.compactLoadButtonHeight(scale: layoutProfile.controlScale))
        .buttonStyle(
            DJControlButtonStyle(
                accentColor: accentColor,
                role: isSynced ? .primary : .secondary,
                cornerRadius: DJControlButtonMetrics.compactCornerRadius
            )
        )
        .shadow(color: accentColor.opacity(isSynced ? 0.38 : 0), radius: isSynced ? 8 : 0)
        .accessibilityLabel("Sync")
        .accessibilityValue(isSynced ? "Aligned" : "Not aligned")
        .accessibilityHint("Matches this deck tempo and beat phase to the opposite deck")
    }
}

#Preview("Deck Sync Button") {
    VStack(spacing: 12) {
        DJDeckSyncButton(
            accentColor: DJTheme.accent(for: .deckA),
            isSynced: false,
            action: {}
        )

        DJDeckSyncButton(
            accentColor: DJTheme.accent(for: .deckA),
            isSynced: true,
            action: {}
        )
    }
    .frame(width: 60)
    .padding()
    .background(Color.black.opacity(0.9))
}

#Preview("Deck Sync Button - Disabled") {
    DJDeckSyncButton(
        accentColor: DJTheme.accent(for: .deckB),
        isSynced: false,
        action: {}
    )
    .frame(width: 60)
    .disabled(true)
    .padding()
    .background(Color.black.opacity(0.9))
}
