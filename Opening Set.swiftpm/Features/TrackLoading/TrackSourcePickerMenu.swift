import SwiftUI

struct TrackSourcePickerMenu: View {
    var bundledSources: [BundledTrackSource]
    var onSelectBundled: (BundledTrackSource) -> Void
    var onSelectLocal: () -> Void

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
            Label("Load Track", systemImage: "square.and.arrow.down")
        }
    }
}

#Preview("With Bundled Samples") {
    TrackSourcePickerMenu(
        bundledSources: DefaultBundledTrackCatalog.defaultSources,
        onSelectBundled: { _ in },
        onSelectLocal: {}
    )
}

#Preview("No Bundled Samples") {
    TrackSourcePickerMenu(
        bundledSources: [],
        onSelectBundled: { _ in },
        onSelectLocal: {}
    )
}
