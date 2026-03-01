import Foundation

struct TrackTimingRawBeatDetection: Equatable, Sendable {
    var estimatedBPM: Double?
    var detectorBeatFrames: [Int]
    var supportBeatFrames: [Int]
    var confidence: Double
}

protocol TrackTimingRawBeatDetecting: Sendable {
    func detectRawBeats(
        samples: [Float],
        sampleRate: Double
    ) -> TrackTimingRawBeatDetection
}

struct SignalAnalyzerRawBeatDetector: TrackTimingRawBeatDetecting {
    private let signalAnalyzer: any TrackTimingSignalAnalyzing

    init(signalAnalyzer: any TrackTimingSignalAnalyzing = DefaultTrackTimingSignalAnalyzer()) {
        self.signalAnalyzer = signalAnalyzer
    }

    func detectRawBeats(
        samples: [Float],
        sampleRate: Double
    ) -> TrackTimingRawBeatDetection {
        let signal = signalAnalyzer.analyze(
            samples: samples,
            sampleRate: sampleRate
        )

        return TrackTimingRawBeatDetection(
            estimatedBPM: signal.estimatedBPM,
            detectorBeatFrames: signal.coarseBeatFrames,
            supportBeatFrames: signal.supportBeatFrames,
            confidence: signal.confidence
        )
    }
}

struct TrackTimingConstGridRefinement: Equatable, Sendable {
    var bpm: Double
    var firstBeatFrame: Int
    var phaseFit: TrackTimingPhaseFitDiagnostics?
}

protocol TrackTimingConstGridRefining: Sendable {
    func refine(
        detectorBeatFrames: [Int],
        sampleRate: Double
    ) -> TrackTimingConstGridRefinement?
}

struct BeatUtilsConstGridRefiner: TrackTimingConstGridRefining {
    private let beatUtils: TrackTimingBeatUtils
    private let minimumBeatFramesForAnalysis: Int
    private let phaseInlierToleranceSeconds: Double

    init(
        beatUtils: TrackTimingBeatUtils = TrackTimingBeatUtils(),
        minimumBeatFramesForAnalysis: Int = 2,
        phaseInlierToleranceSeconds: Double = 0.025
    ) {
        self.beatUtils = beatUtils
        self.minimumBeatFramesForAnalysis = max(2, minimumBeatFramesForAnalysis)
        self.phaseInlierToleranceSeconds = max(0.001, phaseInlierToleranceSeconds)
    }

    func refine(
        detectorBeatFrames: [Int],
        sampleRate: Double
    ) -> TrackTimingConstGridRefinement? {
        guard detectorBeatFrames.count >= minimumBeatFramesForAnalysis,
              sampleRate.isFinite,
              sampleRate > 0 else {
            return nil
        }

        let constantRegions = beatUtils.retrieveConstRegions(
            coarseBeatFrames: detectorBeatFrames,
            sampleRate: sampleRate
        )
        guard let constBPM = beatUtils.makeConstBPM(
            constantRegions: constantRegions,
            sampleRate: sampleRate
        ),
        constBPM.bpm.isFinite,
        constBPM.bpm > 0 else {
            return nil
        }

        let adjustedFirstBeat = beatUtils.adjustPhase(
            firstBeatFrame: constBPM.firstBeatFrame,
            bpm: constBPM.bpm,
            sampleRate: sampleRate,
            coarseBeatFrames: detectorBeatFrames
        )

        return TrackTimingConstGridRefinement(
            bpm: constBPM.bpm,
            firstBeatFrame: adjustedFirstBeat,
            phaseFit: phaseFitMetrics(
                firstBeatFrame: adjustedFirstBeat,
                bpm: constBPM.bpm,
                sampleRate: sampleRate,
                beatFrames: detectorBeatFrames
            )
        )
    }

    private func phaseFitMetrics(
        firstBeatFrame: Int,
        bpm: Double,
        sampleRate: Double,
        beatFrames: [Int]
    ) -> TrackTimingPhaseFitDiagnostics? {
        guard bpm.isFinite,
              bpm > 0,
              sampleRate.isFinite,
              sampleRate > 0,
              beatFrames.count >= 2 else {
            return nil
        }

        let beatLengthFrames = (60 * sampleRate) / bpm
        guard beatLengthFrames.isFinite, beatLengthFrames > 0 else {
            return nil
        }

        let startOffset = positiveModulo(Double(firstBeatFrame), beatLengthFrames)
        let inlierThresholdFrames = phaseInlierToleranceSeconds * sampleRate

        var residualSeconds: [Double] = []
        residualSeconds.reserveCapacity(beatFrames.count)
        var inlierCount = 0

        for beatFrame in beatFrames {
            var offset = positiveModulo(Double(beatFrame) - startOffset, beatLengthFrames)
            if offset > beatLengthFrames / 2 {
                offset -= beatLengthFrames
            }

            let residualFrames = abs(offset)
            if residualFrames < inlierThresholdFrames {
                inlierCount += 1
            }
            residualSeconds.append(residualFrames / sampleRate)
        }

        guard !residualSeconds.isEmpty else {
            return nil
        }

        residualSeconds.sort()
        return TrackTimingPhaseFitDiagnostics(
            inlierCount: inlierCount,
            totalCount: beatFrames.count,
            inlierRatio: Double(inlierCount) / Double(beatFrames.count),
            medianResidualSeconds: residualSeconds[residualSeconds.count / 2],
            maxResidualSeconds: residualSeconds.last ?? 0
        )
    }

    private func positiveModulo(_ value: Double, _ modulo: Double) -> Double {
        guard modulo.isFinite, modulo > 0 else {
            return value
        }
        var normalized = value.truncatingRemainder(dividingBy: modulo)
        if normalized < 0 {
            normalized += modulo
        }
        return normalized
    }
}

protocol TrackTimingFallbackResolving: Sendable {
    func resolve(
        track: Track,
        fallbackBPM: Double
    ) -> TrackTimingAnalysis
}

struct MetadataTrackTimingFallbackResolver: TrackTimingFallbackResolving {
    func resolve(
        track: Track,
        fallbackBPM: Double
    ) -> TrackTimingAnalysis {
        let resolvedBPM = normalizedBPM(track.bpm) ?? max(1, fallbackBPM)
        let markers = buildBeatMarkers(
            bpm: resolvedBPM,
            duration: track.duration,
            phaseOffset: 0,
            firstBeatOffset: 0
        )

        return TrackTimingAnalysis(
            trackID: track.id,
            bpm: resolvedBPM,
            beatMarkers: markers,
            firstBeatOffset: 0,
            beatGridPhaseOffset: 0,
            tempoConfidence: track.bpm == nil ? 0 : 0.25,
            analysisMethod: .metadataFallback
        )
    }

    private func buildBeatMarkers(
        bpm: Double,
        duration: TimeInterval,
        phaseOffset: TimeInterval,
        firstBeatOffset: TimeInterval
    ) -> [BeatGridMarker] {
        guard bpm.isFinite,
              bpm > 0,
              duration.isFinite,
              duration > 0 else {
            return []
        }

        let secondsPerBeat = 60 / bpm
        guard secondsPerBeat.isFinite, secondsPerBeat > 0 else {
            return []
        }

        let phase = TrackTimingAnalysis.normalizedPhaseOffset(
            phaseOffset,
            secondsPerBeat: secondsPerBeat
        )
        let principalBeatNumber = Int(
            ((firstBeatOffset - phase) / secondsPerBeat).rounded(.toNearestOrAwayFromZero)
        )

        let maxBeatNumber = max(
            0,
            Int(((duration - phase) / secondsPerBeat).rounded(.up))
        )
        let markerLimit = min(32_000, maxBeatNumber + 1)

        var markers: [BeatGridMarker] = []
        markers.reserveCapacity(markerLimit)

        for beatNumber in 0..<markerLimit {
            let markerTime = phase + (Double(beatNumber) * secondsPerBeat)
            if markerTime < -0.001 {
                continue
            }
            if markerTime > duration + 0.001 {
                break
            }

            let relativeToPrincipal = beatNumber - principalBeatNumber
            markers.append(
                BeatGridMarker(
                    index: beatNumber,
                    time: max(0, markerTime),
                    isDownbeat: relativeToPrincipal.isMultiple(of: 4),
                    isPhraseBoundary: relativeToPrincipal.isMultiple(of: 16)
                )
            )
        }

        if markers.isEmpty {
            markers.append(
                BeatGridMarker(
                    index: 0,
                    time: 0,
                    isDownbeat: true,
                    isPhraseBoundary: true
                )
            )
        }

        return markers
    }

    private func normalizedBPM(_ value: Double?) -> Double? {
        guard let value, value.isFinite, value > 0 else {
            return nil
        }
        return value
    }
}
