import SwiftUI

struct HomeHeaderSection: View {
    let viewModel: HomeHeaderViewModel
    var isCompact: Bool = false

    var body: some View {
#if DEBUG
        if SwiftUIDebugOptions.printViewChanges {
            let _ = Self._printChanges()
        }
#endif
        VStack(alignment: .leading, spacing: isCompact ? 4 : 8) {
            Text("Opening Set")
                .font(isCompact ? .title3.weight(.bold) : .largeTitle.weight(.bold))

            Text("Current Step: \(viewModel.currentStepTitle)")
                .font(isCompact ? .subheadline.weight(.semibold) : .headline)

            Text("Gate Status: \(viewModel.gateStatus.title)")
                .font(isCompact ? .caption.weight(.semibold) : .subheadline)
                .foregroundStyle(viewModel.gateStatus.color)

            if let engineErrorMessage = viewModel.engineErrorMessage {
                Text(engineErrorMessage)
                    .font(isCompact ? .caption : .subheadline)
                    .foregroundStyle(.red)
            }
        }
    }
}

private extension LessonStepGateStatus {
    var title: String {
        switch self {
        case .locked:
            return "Locked"
        case .ready:
            return "In Progress"
        case .completed:
            return "Completed"
        }
    }

    var color: Color {
        switch self {
        case .locked:
            return .red
        case .ready:
            return .orange
        case .completed:
            return .green
        }
    }
}

#Preview("Header") {
    HomeHeaderSection(
        viewModel: HomeHeaderViewModel(
            currentStepTitle: TutorialStep.beatmatch.title,
            gateStatus: .ready,
            missingRequirements: [.trackLoaded(deck: .deckA)],
            engineErrorMessage: nil
        )
    )
}
