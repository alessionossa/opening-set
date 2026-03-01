import SwiftUI

struct EngineTickLabelView: View {
    let viewModel: EngineTickViewModel

    var body: some View {
#if DEBUG
        if SwiftUIDebugOptions.printViewChanges {
            let _ = Self._printChanges()
        }
#endif
        if let timestamp = viewModel.formattedTimestamp {
            Text("Engine Tick: \(timestamp)")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

#Preview("Tick Label") {
    let viewModel = EngineTickViewModel()
    viewModel.update(
        with: AudioEngineTransportTick(
            timestamp: Date().timeIntervalSince1970,
            deckTimes: [.deckA: 32, .deckB: 8]
        )
    )

    return EngineTickLabelView(viewModel: viewModel)
}
