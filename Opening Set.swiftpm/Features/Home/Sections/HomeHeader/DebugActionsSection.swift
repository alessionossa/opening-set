import SwiftUI

struct DebugActionsSection: View {
    let viewModel: HomeHeaderViewModel
    var isCompact: Bool = false
    let onAdvance: () -> Void
    let onReset: () -> Void

    var body: some View {
#if DEBUG
        if SwiftUIDebugOptions.printViewChanges {
            let _ = Self._printChanges()
        }
#endif
        ViewThatFits(in: .horizontal) {
            HStack(spacing: isCompact ? 8 : 12) {
                advanceButton
                resetButton
            }

            HStack(spacing: 8) {
                advanceButton

                Menu {
                    Button("Reset Fixture") {
                        onReset()
                    }
                } label: {
                    Label("More", systemImage: "ellipsis.circle")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(Color.white.opacity(0.1))
                        )
                }
                .menuStyle(.button)
            }
        }
    }

    private var advanceButton: some View {
        Button(isCompact ? "Advance" : "Advance Step (Debug)") {
            onAdvance()
        }
        .font(.caption.weight(.semibold))
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.white.opacity(0.18))
        )
        .disabled(!viewModel.canAdvance)
    }

    private var resetButton: some View {
        Button("Reset Fixture") {
            onReset()
        }
        .font(.caption.weight(.semibold))
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.white.opacity(0.1))
        )
    }
}

#Preview("Debug Actions") {
    DebugActionsSection(
        viewModel: HomeHeaderViewModel(
            currentStepTitle: TutorialStep.summary.title,
            gateStatus: .completed,
            missingRequirements: [],
            engineErrorMessage: nil
        ),
        onAdvance: {},
        onReset: {}
    )
}
