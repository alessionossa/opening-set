import Foundation

protocol TrackTimingAnalyzing: Sendable {
    func analyze(track: Track) async throws -> TrackTimingAnalysisOutcome
}

enum TrackTimingAnalysisError: Error, LocalizedError, Equatable, Sendable {
    case invalidTrackDuration(trackID: Track.ID, duration: TimeInterval)
    case bundledResourceMissing(fileName: String)
    case localFileUnavailable(path: String)
    case permissionDenied(path: String)
    case decodingFailed(trackID: Track.ID, message: String)

    var errorDescription: String? {
        switch self {
        case .invalidTrackDuration(let trackID, let duration):
            return "Track \(trackID.rawValue) has invalid duration \(duration.formatted())."
        case .bundledResourceMissing(let fileName):
            return "Bundled track resource \(fileName) is unavailable."
        case .localFileUnavailable(let path):
            return "Local track file is unavailable at \(path)."
        case .permissionDenied(let path):
            return "Opening Set does not have permission to read \(path)."
        case .decodingFailed(let trackID, let message):
            return "Unable to decode \(trackID.rawValue): \(message)"
        }
    }
}

struct TrackTimingAnalysisCacheKey: Hashable, Sendable {
    var analysisVersion: Int
    var fingerprint: String
}

protocol TrackTimingTrackURLResolving: Sendable {
    func resolveURL(for track: Track) throws -> URL
}

struct DefaultTrackTimingTrackURLResolver: TrackTimingTrackURLResolving {
    private let bundleProvider: @Sendable () -> Bundle
    private let fileExists: @Sendable (String) -> Bool
    private let fileReadable: @Sendable (String) -> Bool

    init(
        bundleProvider: @escaping @Sendable () -> Bundle = { .main },
        fileExists: @escaping @Sendable (String) -> Bool = { FileManager.default.fileExists(atPath: $0) },
        fileReadable: @escaping @Sendable (String) -> Bool = { FileManager.default.isReadableFile(atPath: $0) }
    ) {
        self.bundleProvider = bundleProvider
        self.fileExists = fileExists
        self.fileReadable = fileReadable
    }

    func resolveURL(for track: Track) throws -> URL {
        switch track.source.kind {
        case .bundledSample:
            let fileName = track.source.reference
            let fileURL = URL(fileURLWithPath: fileName)
            let resourceName = fileURL.deletingPathExtension().lastPathComponent
            let fileExtension = fileURL.pathExtension

            if let resourceURL = bundleProvider().url(
                forResource: resourceName,
                withExtension: fileExtension.isEmpty ? nil : fileExtension
            ) {
                return resourceURL
            }

            throw TrackTimingAnalysisError.bundledResourceMissing(fileName: fileName)

        case .localLibrary:
            let url = URL(fileURLWithPath: track.source.reference).standardizedFileURL
            let path = url.path

            guard fileExists(path) else {
                throw TrackTimingAnalysisError.localFileUnavailable(path: path)
            }

            guard fileReadable(path) else {
                throw TrackTimingAnalysisError.permissionDenied(path: path)
            }

            return url
        }
    }
}
