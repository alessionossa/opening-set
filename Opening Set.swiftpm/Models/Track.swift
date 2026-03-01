import Foundation

struct Track: Identifiable, Codable, Equatable, Hashable, Sendable {
    struct ID: RawRepresentable, Codable, Hashable, Sendable {
        let rawValue: String

        init(rawValue: String) {
            self.rawValue = rawValue
        }
    }

    let id: ID
    var title: String
    var artist: String
    var duration: TimeInterval
    var bpm: Double?
    var source: TrackSource

    init(
        id: ID,
        title: String,
        artist: String,
        duration: TimeInterval,
        bpm: Double? = nil,
        source: TrackSource
    ) {
        self.id = id
        self.title = title
        self.artist = artist
        self.duration = max(0, duration)
        self.bpm = bpm
        self.source = source
    }
}

struct TrackSource: Codable, Equatable, Hashable, Sendable {
    var kind: TrackSourceKind
    var reference: String
}

enum TrackSourceKind: String, Codable, CaseIterable, Sendable {
    case bundledSample
    case localLibrary
}
