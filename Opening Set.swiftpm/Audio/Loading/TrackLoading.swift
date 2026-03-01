import AVFoundation
import Foundation
import UniformTypeIdentifiers

struct BundledTrackSource: Identifiable, Equatable, Hashable, Sendable {
    var id: String
    var title: String
    var artist: String
    var fileName: String
    var bpmHint: Double?
}

protocol BundledTrackCatalogProviding: Sendable {
    var bundledSources: [BundledTrackSource] { get }
}

struct DefaultBundledTrackCatalog: BundledTrackCatalogProviding {
    var bundledSources: [BundledTrackSource]

    init(bundledSources: [BundledTrackSource] = Self.defaultSources) {
        self.bundledSources = bundledSources
    }

    static let defaultSources: [BundledTrackSource] = [
        BundledTrackSource(
            id: "sample.sunrise",
            title: "Play House - EDM or something",
            artist: "Play House",
            fileName: "Play House - EDM or something.mp3",
            bpmHint: 124.0
        ),
        BundledTrackSource(
            id: "sample.neon",
            title: "Play House - Say Sorry",
            artist: "Play House",
            fileName: "Play House - Say Sorry.mp3",
            bpmHint: 124.2
        )
    ]
}

enum TrackLoadingError: Error, LocalizedError, Equatable, Sendable {
    case bundledResourceMissing(fileName: String)
    case fileUnavailable(fileName: String)
    case permissionDenied(fileName: String)
    case unsupportedFormat(fileExtension: String)
    case unreadableFile(fileName: String)
    case invalidMetadata(fileName: String)

    var errorDescription: String? {
        switch self {
        case .bundledResourceMissing(let fileName):
            return "Bundled track \(fileName) is unavailable."
        case .fileUnavailable(let fileName):
            return "The file \(fileName) could not be found."
        case .permissionDenied(let fileName):
            return "Opening Set does not have permission to read \(fileName)."
        case .unsupportedFormat(let fileExtension):
            return "Unsupported file type .\(fileExtension). Choose MP3, WAV, AAC, AIFF, CAF, M4A, or MP4 audio."
        case .unreadableFile(let fileName):
            return "\(fileName) could not be read. The file may be corrupted or unsupported."
        case .invalidMetadata(let fileName):
            return "\(fileName) is missing required metadata (duration/title) for this lesson."
        }
    }
}

struct TrackLoadMetadata: Equatable, Sendable {
    var duration: TimeInterval
    var title: String?
    var artist: String?
    var bpm: Double?
}

protocol TrackMetadataExtracting: Sendable {
    func extractMetadata(from fileURL: URL) throws -> TrackLoadMetadata
}

struct AVFoundationTrackMetadataExtractor: TrackMetadataExtracting {
    func extractMetadata(from fileURL: URL) throws -> TrackLoadMetadata {
        do {
            let audioFile = try AVAudioFile(forReading: fileURL)
            let sampleRate = audioFile.processingFormat.sampleRate
            let duration: TimeInterval

            if sampleRate > 0 {
                duration = Double(audioFile.length) / sampleRate
            } else {
                duration = 0
            }

            let asset = AVURLAsset(url: fileURL)
            let commonMetadata = asset.commonMetadata

            let title = metadataValue(identifier: .commonIdentifierTitle, in: commonMetadata)
            let artist = metadataValue(identifier: .commonIdentifierArtist, in: commonMetadata)

            return TrackLoadMetadata(
                duration: duration,
                title: title,
                artist: artist,
                bpm: nil
            )
        } catch {
            throw TrackLoadingError.unreadableFile(fileName: fileURL.lastPathComponent)
        }
    }

    private func metadataValue(
        identifier: AVMetadataIdentifier,
        in metadata: [AVMetadataItem]
    ) -> String? {
        AVMetadataItem
            .metadataItems(from: metadata, filteredByIdentifier: identifier)
            .first?
            .stringValue?
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

protocol TrackLoading: Sendable {
    func loadBundledTrack(from source: BundledTrackSource) async throws -> Track
    func loadLocalTrack(from fileURL: URL) async throws -> Track
}

actor DefaultTrackLoader: TrackLoading {
    private static let defaultSupportedFileExtensions: Set<String> = [
        "aac", "aif", "aiff", "caf", "m4a", "mp3", "mp4", "wav"
    ]

    private let metadataExtractor: any TrackMetadataExtracting
    private let bundleProvider: () -> Bundle
    private let fileExists: @Sendable (String) -> Bool
    private let fileReadable: @Sendable (String) -> Bool
    private let supportedFileExtensions: Set<String>

    init(
        metadataExtractor: any TrackMetadataExtracting = AVFoundationTrackMetadataExtractor(),
        bundleProvider: @escaping () -> Bundle = { .main },
        fileExists: @escaping @Sendable (String) -> Bool = { FileManager.default.fileExists(atPath: $0) },
        fileReadable: @escaping @Sendable (String) -> Bool = { FileManager.default.isReadableFile(atPath: $0) },
        supportedFileExtensions: Set<String>? = nil
    ) {
        self.metadataExtractor = metadataExtractor
        self.bundleProvider = bundleProvider
        self.fileExists = fileExists
        self.fileReadable = fileReadable
        self.supportedFileExtensions = supportedFileExtensions ?? Self.defaultSupportedFileExtensions
    }

    func loadBundledTrack(from source: BundledTrackSource) async throws -> Track {
        let fileURL = try resolveBundledURL(fileName: source.fileName)

        return try makeTrack(
            from: fileURL,
            id: Track.ID(rawValue: source.id),
            source: TrackSource(kind: .bundledSample, reference: source.fileName),
            fallbackTitle: source.title,
            fallbackArtist: source.artist,
            bpmHint: source.bpmHint
        )
    }

    func loadLocalTrack(from fileURL: URL) async throws -> Track {
        let normalizedURL = fileURL.standardizedFileURL
        let fileName = normalizedURL.lastPathComponent

        guard normalizedURL.isFileURL else {
            throw TrackLoadingError.fileUnavailable(fileName: fileName)
        }

        try validateSupportedFormat(for: normalizedURL)

        let path = normalizedURL.path
        guard fileExists(path) else {
            throw TrackLoadingError.fileUnavailable(fileName: fileName)
        }

        guard fileReadable(path) else {
            throw TrackLoadingError.permissionDenied(fileName: fileName)
        }

        return try makeTrack(
            from: normalizedURL,
            id: Track.ID(rawValue: "local.\(path)"),
            source: TrackSource(kind: .localLibrary, reference: path),
            fallbackTitle: normalizedURL.deletingPathExtension().lastPathComponent,
            fallbackArtist: "Local File",
            bpmHint: nil
        )
    }

    private func resolveBundledURL(fileName: String) throws -> URL {
        let fileURL = URL(fileURLWithPath: fileName)
        let resourceName = fileURL.deletingPathExtension().lastPathComponent
        let fileExtension = fileURL.pathExtension

        if let url = bundleProvider().url(
            forResource: resourceName,
            withExtension: fileExtension.isEmpty ? nil : fileExtension
        ) {
            return url
        }

        throw TrackLoadingError.bundledResourceMissing(fileName: fileName)
    }

    private func validateSupportedFormat(for fileURL: URL) throws {
        let fileExtension = fileURL.pathExtension.lowercased()
        guard !fileExtension.isEmpty else {
            throw TrackLoadingError.unsupportedFormat(fileExtension: "unknown")
        }

        if supportedFileExtensions.contains(fileExtension) {
            return
        }

        if let type = UTType(filenameExtension: fileExtension), type.conforms(to: .audio) {
            return
        }

        throw TrackLoadingError.unsupportedFormat(fileExtension: fileExtension)
    }

    private func makeTrack(
        from fileURL: URL,
        id: Track.ID,
        source: TrackSource,
        fallbackTitle: String,
        fallbackArtist: String,
        bpmHint: Double?
    ) throws -> Track {
        let metadata: TrackLoadMetadata

        do {
            metadata = try metadataExtractor.extractMetadata(from: fileURL)
        } catch let error as TrackLoadingError {
            throw error
        } catch {
            throw TrackLoadingError.unreadableFile(fileName: fileURL.lastPathComponent)
        }

        guard metadata.duration.isFinite, metadata.duration > 0 else {
            throw TrackLoadingError.invalidMetadata(fileName: fileURL.lastPathComponent)
        }

        let normalizedTitle = normalize(metadata.title) ?? fallbackTitle
        let normalizedArtist = normalize(metadata.artist) ?? fallbackArtist
        let normalizedBPM = normalizedBPM(metadata.bpm) ?? normalizedBPM(bpmHint)

        return Track(
            id: id,
            title: normalizedTitle,
            artist: normalizedArtist,
            duration: metadata.duration,
            bpm: normalizedBPM,
            source: source
        )
    }

    private func normalize(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private func normalizedBPM(_ value: Double?) -> Double? {
        guard let value, value.isFinite, value > 0 else {
            return nil
        }
        return value
    }
}
