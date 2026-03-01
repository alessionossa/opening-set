import SwiftUI

struct LessonShellView: View {
    let homeContainer: HomeFeatureContainer
    @State private var viewModel: LessonShellViewModel

    init(homeContainer: HomeFeatureContainer) {
        self.homeContainer = homeContainer
        _viewModel = State(
            initialValue: LessonShellViewModel(homeViewModel: homeContainer.homeViewModel)
        )
    }

    var body: some View {
        switch viewModel.screen {
        case .intro:
            LessonIntroView(onStart: viewModel.startLesson)
        case .workspace:
            tutorialWorkspaceView
        case .summary:
            LessonSummaryView(
                snapshot: viewModel.summarySnapshot,
                onOpenFreePlay: viewModel.openFreePlayWorkspace,
                onRestart: viewModel.restartLesson
            )
        case .freePlay:
            freePlayWorkspaceView
        }
    }

    private var tutorialWorkspaceView: some View {
        HomeView(
            container: homeContainer,
            guidanceTarget: viewModel.workspaceGuidanceTarget,
            additionalGuidanceTargets: viewModel.workspaceSecondaryGuidanceTargets,
            onRestartClassFromHomePage: viewModel.restartLesson
        )
            .safeAreaInset(edge: .bottom, spacing: 0) {
                workspaceLessonBar
            }
    }

    private var freePlayWorkspaceView: some View {
        HomeView(
            container: homeContainer,
            guidanceTarget: nil,
            onRestartClassFromHomePage: viewModel.restartLesson
        )
    }

    private var workspaceLessonBar: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) {
                lessonInstructionContent

                Spacer(minLength: 0)

                lessonAdvanceButton
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            VStack(alignment: .leading, spacing: 10) {
                lessonInstructionContent
                lessonAdvanceButton
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
        }
        .background(
            Rectangle()
                .fill(.black.opacity(0.78))
        )
        .overlay {
            Rectangle()
                .stroke(Color.white.opacity(0.1), lineWidth: 1)
        }
        .environment(\.colorScheme, .dark)
    }

    private var lessonInstructionContent: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Step: \(viewModel.progress.currentStep.title)")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white.opacity(0.88))
                .lineLimit(1)

            Text(workspaceInstructionText)
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.72))
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var lessonAdvanceButton: some View {
        Button(action: viewModel.advanceLessonIfPossible) {
            Text(viewModel.workspaceAdvanceTitle)
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
        }
        .buttonStyle(.borderedProminent)
        .tint(.mint)
        .disabled(!viewModel.canAdvanceFromWorkspace)
    }

    private var workspaceInstructionText: String {
        if viewModel.canAdvanceFromWorkspace {
            return "Step complete. Continue when you are ready."
        }

        return viewModel.workspacePrimaryRequirementInstruction ?? "Follow the lesson instruction to continue."
    }
}

#Preview("Intro") {
    LessonShellView(homeContainer: .fixture(.introStart))
}

#Preview("Workspace") {
    LessonShellView(homeContainer: .fixture(.beatmatchReady))
}

#Preview("Summary") {
    LessonShellView(homeContainer: .fixture(.summaryReady))
}
