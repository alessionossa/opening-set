import SwiftUI

struct LessonIntroView: View {
    var onStart: () -> Void

    private let objectives: [String] = [
        "Load tracks on both decks.",
        "Match BPM and phrase timing.",
        "Complete a first EQ + crossfader transition."
    ]

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.03, green: 0.05, blue: 0.1),
                    Color(red: 0.06, green: 0.12, blue: 0.2)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Opening Set")
                        .font(.system(.largeTitle, design: .rounded).weight(.bold))

                    Text("Learn your first DJ transition with guided, hands-on practice.")
                        .font(.title3.weight(.medium))
                        .foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: 10) {
                    ForEach(objectives, id: \.self) { objective in
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.headline)
                                .foregroundStyle(.cyan)
                                .padding(.top, 1)

                            Text(objective)
                                .font(.headline)
                                .foregroundStyle(.primary)
                        }
                    }
                }

                Spacer()

                Button(action: onStart) {
                    Text("Start Lesson")
                        .font(.headline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                }
                .buttonStyle(.borderedProminent)
                .tint(.cyan)
            }
            .padding(28)
            .frame(maxWidth: 760, maxHeight: .infinity, alignment: .topLeading)
        }
        .preferredColorScheme(.dark)
    }
}

#Preview {
    LessonIntroView(onStart: {})
}
