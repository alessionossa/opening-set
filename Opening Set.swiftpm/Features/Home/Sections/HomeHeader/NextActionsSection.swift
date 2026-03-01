import SwiftUI

struct NextActionsSection: View {
    let viewModel: HomeHeaderViewModel
    var isCompact: Bool = false

    var body: some View {
#if DEBUG
        if SwiftUIDebugOptions.printViewChanges {
            let _ = Self._printChanges()
        }
#endif
        if !viewModel.missingRequirements.isEmpty {
            VStack(alignment: .leading, spacing: isCompact ? 4 : 8) {
                Text("Next Actions")
                    .font(isCompact ? .subheadline.weight(.semibold) : .title3.weight(.semibold))

                ForEach(displayedRequirements) { requirement in
                    Text("- \(requirement.instruction)")
                        .font(isCompact ? .caption : .body)
                        .lineLimit(isCompact ? 2 : nil)
                }

                if isCompact && viewModel.missingRequirements.count > displayedRequirements.count {
                    let remainingCount = viewModel.missingRequirements.count - displayedRequirements.count
                    Text("+\(remainingCount) more")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var displayedRequirements: [LessonRequirement] {
        guard isCompact else {
            return viewModel.missingRequirements
        }

        return Array(viewModel.missingRequirements.prefix(2))
    }
}

#Preview("Next Actions") {
    NextActionsSection(
        viewModel: HomeHeaderViewModel(
            currentStepTitle: TutorialStep.loadTracks.title,
            gateStatus: .locked,
            missingRequirements: [
                .trackLoaded(deck: .deckA),
                .trackLoaded(deck: .deckB)
            ],
            engineErrorMessage: nil
        )
    )
}
