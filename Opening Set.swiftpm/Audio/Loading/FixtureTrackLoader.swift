import Foundation

struct FixtureTrackLoader: TrackLoading {
    func loadBundledTrack(from source: BundledTrackSource) async throws -> Track {
        Track(
            id: .init(rawValue: source.id),
            title: source.title,
            artist: source.artist,
            duration: 180,
            bpm: source.bpmHint,
            source: TrackSource(kind: .bundledSample, reference: source.fileName)
        )
    }

    func loadLocalTrack(from fileURL: URL) async throws -> Track {
        throw TrackLoadingError.fileUnavailable(fileName: fileURL.lastPathComponent)
    }
}
