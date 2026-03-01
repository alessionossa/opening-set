import Foundation

struct DeckWaveformTimingState: Equatable, Sendable {
    var trackID: Track.ID
    var bpm: Double
    var firstBeatOffset: TimeInterval
    var beatGridPhaseOffset: TimeInterval
    var beatMarkerCount: Int
    var tempoConfidence: Double
    var analysisMethod: TrackTimingAnalysisMethod

    init(analysis: TrackTimingAnalysis) {
        self.trackID = analysis.trackID
        self.bpm = analysis.bpm
        self.firstBeatOffset = analysis.firstBeatOffset
        self.beatGridPhaseOffset = analysis.beatGridPhaseOffset
        self.beatMarkerCount = analysis.beatMarkers.count
        self.tempoConfidence = analysis.tempoConfidence
        self.analysisMethod = analysis.analysisMethod
    }
}
