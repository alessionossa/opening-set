import Foundation

actor FixtureTrackTimingAnalysisService: TrackTimingAnalyzing {
    private let fallbackBPM: Double

    init(fallbackBPM: Double = 120) {
        self.fallbackBPM = max(1, fallbackBPM)
    }

    func analyze(track: Track) async throws -> TrackTimingAnalysisOutcome {
        guard track.duration.isFinite, track.duration > 0 else {
            throw TrackTimingAnalysisError.invalidTrackDuration(
                trackID: track.id,
                duration: track.duration
            )
        }

        let bpm = normalizedBPM(track.bpm) ?? fallbackBPM
        let method: TrackTimingAnalysisMethod = track.bpm == nil ? .metadataFallback : .audioDetected
        let confidence = track.bpm == nil ? 0.2 : 0.85
        let markers = buildBeatMarkers(
            bpm: bpm,
            duration: track.duration
        )

        let analysis = TrackTimingAnalysis(
            trackID: track.id,
            bpm: bpm,
            beatMarkers: markers,
            firstBeatOffset: 0,
            beatGridPhaseOffset: 0,
            tempoConfidence: confidence,
            analysisMethod: method
        )

        return TrackTimingAnalysisOutcome(
            analysis: analysis,
            source: .computed
        )
    }

    private func buildBeatMarkers(
        bpm: Double,
        duration: TimeInterval
    ) -> [BeatGridMarker] {
        guard bpm > 0 else {
            return []
        }

        let secondsPerBeat = 60 / bpm
        guard secondsPerBeat.isFinite, secondsPerBeat > 0 else {
            return []
        }

        let beatCount = max(1, min(8_000, Int((duration / secondsPerBeat).rounded(.up))))
        return (0..<beatCount).map { beatIndex in
            BeatGridMarker(
                index: beatIndex,
                time: Double(beatIndex) * secondsPerBeat,
                isDownbeat: beatIndex.isMultiple(of: 4),
                isPhraseBoundary: beatIndex.isMultiple(of: 16)
            )
        }
    }

    private func normalizedBPM(_ value: Double?) -> Double? {
        guard let value, value.isFinite, value > 0 else {
            return nil
        }
        return value
    }
}
