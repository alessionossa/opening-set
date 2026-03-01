import SwiftUI

struct LessonSummaryView: View {
    let snapshot: LessonSummarySnapshot
    var onOpenFreePlay: () -> Void
    var onRestart: () -> Void

    var body: some View {
        ZStack {
            backgroundLayer

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    celebrationCard
                    progressCard
                    learnedActionsCard

                    if !snapshot.missingRequirementInstructions.isEmpty {
                        remainingFocusCard
                    }

                    actionButtons
                }
                .padding(28)
                .frame(maxWidth: 860, alignment: .leading)
            }
            .frame(maxWidth: .infinity)
        }
        .preferredColorScheme(.dark)
    }

    private var backgroundLayer: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.03, green: 0.06, blue: 0.11),
                    Color(red: 0.02, green: 0.14, blue: 0.22),
                    Color(red: 0.01, green: 0.08, blue: 0.14)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()
            .opacity(0.9)
        }
    }

    private var celebrationCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: snapshot.isFinalized ? "party.popper.fill" : "star.bubble.fill")
                    .font(.title2.weight(.bold))
                    .foregroundStyle(.yellow)

                Text(snapshot.isFinalized ? "Nice Mix! Lesson Complete" : "Great Run! Transition Summary")
                    .font(.system(.largeTitle, design: .rounded).weight(.bold))
            }

            Text(summarySubtitle)
                .font(.headline)
                .foregroundStyle(.white.opacity(0.88))
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color.white.opacity(0.09))
        )
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Color.white.opacity(0.18), lineWidth: 1)
        }
    }

    private var progressCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Session Progress")
                .font(.title3.weight(.semibold))

            Text("\(snapshot.completedStepCount) of \(snapshot.totalStepCount) steps completed")
                .font(.subheadline)
                .foregroundStyle(.secondary)

            ProgressView(
                value: Double(snapshot.completedStepCount),
                total: Double(max(snapshot.totalStepCount, 1))
            )
            .tint(.cyan)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.white.opacity(0.06))
        )
    }

    private var learnedActionsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("What You Learned")
                .font(.title3.weight(.semibold))

            if snapshot.learnedActions.isEmpty {
                Text("Complete more lesson steps to unlock your learning recap.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(snapshot.learnedActions) { action in
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: action.symbolName)
                            .font(.headline)
                            .foregroundStyle(.mint)
                            .frame(width: 22)

                        VStack(alignment: .leading, spacing: 3) {
                            Text(action.title)
                                .font(.body.weight(.semibold))
                                .foregroundStyle(.primary)

                            Text(action.detail)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color.white.opacity(0.05))
                    )
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.white.opacity(0.06))
        )
    }

    private var remainingFocusCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Still To Tighten Up")
                .font(.title3.weight(.semibold))

            ForEach(snapshot.missingRequirementInstructions, id: \.self) { instruction in
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                        .foregroundStyle(.orange)
                        .padding(.top, 1)

                    Text(instruction)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.orange.opacity(0.12))
        )
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.orange.opacity(0.35), lineWidth: 1)
        }
    }

    private var actionButtons: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button(action: onOpenFreePlay) {
                VStack(alignment: .center, spacing: 2) {
                    Text("Keep mixing")
                        .font(.headline.weight(.semibold))
                    Text("Keep mixing with the full controller and no lesson coaching cues.")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.84))
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 10)
            }
            .buttonStyle(.borderedProminent)
            .tint(.mint)

            Button(action: onRestart) {
                Text("Restart Tutorial")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
            }
            .buttonStyle(.bordered)
        }
        .padding(.top, 4)
    }

    private var summarySubtitle: String {
        if snapshot.isFinalized {
            return "You completed the guided journey from loading tracks to executing your first transition."
        }

        return "Your first transition is mapped out. Jump into free-play or finalize this run."
    }
}

#Preview("Ready to Finalize") {
    LessonSummaryView(
        snapshot: LessonSummarySnapshot(
            progress: LessonProgressState(
                flowState: .completed,
                currentStep: .summary,
                completedSteps: [.intro, .loadTracks, .deckBasics, .beatmatch, .eqBalance, .crossfadeTransition],
                lastUnlockedStep: .summary
            ),
            evaluation: LessonStepEvaluation(
                step: .crossfadeTransition,
                status: .completed,
                missingUnlockRequirements: [],
                missingCompletionRequirements: []
            )
        ),
        onOpenFreePlay: {},
        onRestart: {}
    )
}

#Preview("Completed") {
    LessonSummaryView(
        snapshot: LessonSummarySnapshot(
            progress: LessonProgressState(
                flowState: .completed,
                currentStep: .summary,
                completedSteps: [.intro, .loadTracks, .deckBasics, .beatmatch, .eqBalance, .crossfadeTransition],
                lastUnlockedStep: .summary
            ),
            evaluation: LessonStepEvaluation(
                step: .crossfadeTransition,
                status: .completed,
                missingUnlockRequirements: [],
                missingCompletionRequirements: []
            )
        ),
        onOpenFreePlay: {},
        onRestart: {}
    )
}
