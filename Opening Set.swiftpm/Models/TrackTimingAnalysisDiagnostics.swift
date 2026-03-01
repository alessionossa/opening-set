import Foundation

enum TrackTimingAnalysisPath: String, Codable, CaseIterable, Equatable, Hashable, Sendable {
    case audioDetected
    case metadataFallback
}

enum TrackTimingFallbackReason: String, Codable, CaseIterable, Equatable, Hashable, Sendable {
    case detectorBeatCountInsufficient
    case constGridUnresolved
    case phaseFitInsufficient
}

struct TrackTimingPhaseFitDiagnostics: Equatable, Hashable, Sendable, Codable {
    var inlierCount: Int
    var totalCount: Int
    var inlierRatio: Double
    var medianResidualSeconds: Double
    var maxResidualSeconds: Double
}

struct TrackTimingAnalysisDiagnostics: Equatable, Hashable, Sendable, Codable {
    var path: TrackTimingAnalysisPath
    var fallbackReason: TrackTimingFallbackReason?
    var detectorBeatCount: Int
    var supportBeatCount: Int
    var firstDetectorBeatSeconds: TimeInterval?
    var firstSupportBeatSeconds: TimeInterval?
    var detectorPhaseFit: TrackTimingPhaseFitDiagnostics?
    var detectorConfidence: Double

    init(
        path: TrackTimingAnalysisPath,
        fallbackReason: TrackTimingFallbackReason? = nil,
        detectorBeatCount: Int,
        supportBeatCount: Int,
        firstDetectorBeatSeconds: TimeInterval?,
        firstSupportBeatSeconds: TimeInterval?,
        detectorPhaseFit: TrackTimingPhaseFitDiagnostics?,
        detectorConfidence: Double
    ) {
        self.path = path
        self.fallbackReason = fallbackReason
        self.detectorBeatCount = detectorBeatCount
        self.supportBeatCount = supportBeatCount
        self.firstDetectorBeatSeconds = firstDetectorBeatSeconds
        self.firstSupportBeatSeconds = firstSupportBeatSeconds
        self.detectorPhaseFit = detectorPhaseFit
        self.detectorConfidence = min(1, max(0, detectorConfidence))
    }
}
