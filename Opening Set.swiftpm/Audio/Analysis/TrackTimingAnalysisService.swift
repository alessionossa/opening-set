import Foundation

actor DefaultTrackTimingAnalysisService: TrackTimingAnalyzing {
    static let analysisVersion = 7
    private static let minimumDetectorBeatFramesForPrimaryPath = 8
    private static let minimumDetectorInlierRatioForPrimaryPath = 0.35
    private static let maximumDetectorMedianResidualSecondsForPrimaryPath = 0.12
    private static let maximumDetectorMaxResidualSecondsForPrimaryPath = 0.26

    private struct ComputedAnalysis: Sendable {
        var analysis: TrackTimingAnalysis
        var diagnostics: TrackTimingAnalysisDiagnostics
    }

    private let urlResolver: any TrackTimingTrackURLResolving
    private let decoder: any TrackTimingAudioDecoding
    private let rawBeatDetector: any TrackTimingRawBeatDetecting
    private let constGridRefiner: any TrackTimingConstGridRefining
    private let fallbackResolver: any TrackTimingFallbackResolving
    private let fallbackBPM: Double

    private var cache: [TrackTimingAnalysisCacheKey: ComputedAnalysis] = [:]
    private var inFlightTasks: [TrackTimingAnalysisCacheKey: Task<ComputedAnalysis, Error>] = [:]

    init(
        urlResolver: any TrackTimingTrackURLResolving = DefaultTrackTimingTrackURLResolver(),
        decoder: any TrackTimingAudioDecoding = AVFoundationTrackTimingAudioDecoder(),
        signalAnalyzer: any TrackTimingSignalAnalyzing = DefaultTrackTimingSignalAnalyzer(),
        rawBeatDetector: (any TrackTimingRawBeatDetecting)? = nil,
        constGridRefiner: any TrackTimingConstGridRefining = BeatUtilsConstGridRefiner(),
        fallbackResolver: any TrackTimingFallbackResolving = MetadataTrackTimingFallbackResolver(),
        fallbackBPM: Double = 120
    ) {
        self.urlResolver = urlResolver
        self.decoder = decoder
        self.rawBeatDetector = rawBeatDetector ?? SignalAnalyzerRawBeatDetector(signalAnalyzer: signalAnalyzer)
        self.constGridRefiner = constGridRefiner
        self.fallbackResolver = fallbackResolver
        self.fallbackBPM = fallbackBPM
    }

    func analyze(track: Track) async throws -> TrackTimingAnalysisOutcome {
        guard track.duration.isFinite, track.duration > 0 else {
            throw TrackTimingAnalysisError.invalidTrackDuration(
                trackID: track.id,
                duration: track.duration
            )
        }

        let key = cacheKey(for: track)
        if let cached = cache[key] {
            return TrackTimingAnalysisOutcome(
                analysis: cached.analysis,
                source: .cache,
                diagnostics: cached.diagnostics
            )
        }

        if let task = inFlightTasks[key] {
            let computed = try await task.value
            return TrackTimingAnalysisOutcome(
                analysis: computed.analysis,
                source: .computed,
                diagnostics: computed.diagnostics
            )
        }

        let urlResolver = self.urlResolver
        let decoder = self.decoder
        let rawBeatDetector = self.rawBeatDetector
        let constGridRefiner = self.constGridRefiner
        let fallbackResolver = self.fallbackResolver
        let fallbackBPM = self.fallbackBPM

        let task = Task.detached(priority: .utility) {
            try Self.computeAnalysis(
                track: track,
                urlResolver: urlResolver,
                decoder: decoder,
                rawBeatDetector: rawBeatDetector,
                constGridRefiner: constGridRefiner,
                fallbackResolver: fallbackResolver,
                fallbackBPM: fallbackBPM
            )
        }
        inFlightTasks[key] = task

        defer {
            inFlightTasks[key] = nil
        }

        let computed = try await task.value
        cache[key] = computed

        return TrackTimingAnalysisOutcome(
            analysis: computed.analysis,
            source: .computed,
            diagnostics: computed.diagnostics
        )
    }

    private func cacheKey(for track: Track) -> TrackTimingAnalysisCacheKey {
        let durationMillis = Int((track.duration * 1_000).rounded(.toNearestOrAwayFromZero))
        let fingerprint = [
            track.id.rawValue,
            track.source.kind.rawValue,
            track.source.reference,
            String(durationMillis)
        ].joined(separator: "|")

        return TrackTimingAnalysisCacheKey(
            analysisVersion: Self.analysisVersion,
            fingerprint: fingerprint
        )
    }

    private static func computeAnalysis(
        track: Track,
        urlResolver: any TrackTimingTrackURLResolving,
        decoder: any TrackTimingAudioDecoding,
        rawBeatDetector: any TrackTimingRawBeatDetecting,
        constGridRefiner: any TrackTimingConstGridRefining,
        fallbackResolver: any TrackTimingFallbackResolving,
        fallbackBPM: Double
    ) throws -> ComputedAnalysis {
        let fileURL = try urlResolver.resolveURL(for: track)
        let decodedAudio = try decoder.decodeMonoAudio(
            from: fileURL,
            trackID: track.id
        )

        let beatDetection = rawBeatDetector.detectRawBeats(
            samples: decodedAudio.samples,
            sampleRate: decodedAudio.sampleRate
        )

        let sampleRate = decodedAudio.sampleRate
        let refinement = constGridRefiner.refine(
            detectorBeatFrames: beatDetection.detectorBeatFrames,
            sampleRate: sampleRate
        )
        let detectorPhaseFit = refinement?.phaseFit

        let baseDiagnostics = makeDiagnostics(
            path: .audioDetected,
            fallbackReason: nil,
            detection: beatDetection,
            sampleRate: sampleRate,
            phaseFit: detectorPhaseFit
        )

        let insufficiency = detectorInsufficiencyReason(
            detectorBeatFrames: beatDetection.detectorBeatFrames,
            hasRefinement: refinement != nil,
            phaseFit: detectorPhaseFit
        )
        guard insufficiency == nil else {
            let fallbackAnalysis = fallbackResolver.resolve(
                track: track,
                fallbackBPM: fallbackBPM
            )
            let diagnostics = makeDiagnostics(
                path: .metadataFallback,
                fallbackReason: insufficiency,
                detection: beatDetection,
                sampleRate: sampleRate,
                phaseFit: detectorPhaseFit
            )
            return ComputedAnalysis(
                analysis: fallbackAnalysis,
                diagnostics: diagnostics
            )
        }

        guard let refinement else {
            let fallbackAnalysis = fallbackResolver.resolve(
                track: track,
                fallbackBPM: fallbackBPM
            )
            let diagnostics = makeDiagnostics(
                path: .metadataFallback,
                fallbackReason: .constGridUnresolved,
                detection: beatDetection,
                sampleRate: sampleRate,
                phaseFit: detectorPhaseFit
            )
            return ComputedAnalysis(
                analysis: fallbackAnalysis,
                diagnostics: diagnostics
            )
        }

        let secondsPerBeat = 60 / refinement.bpm
        // Keep numerical output stable and UI-aligned by ignoring the phase-fit
        // and forcing the anchor to exactly `stepSizeFrames / 2`.
        let stepSizeFrames = max(1, Int((sampleRate * TrackTimingConstants.defaultStepSeconds).rounded(.toNearestOrAwayFromZero)))
        let firstBeatOffset = max(0, Double(stepSizeFrames / 2) / sampleRate)
        let beatGridPhaseOffset = TrackTimingAnalysis.normalizedPhaseOffset(
            firstBeatOffset,
            secondsPerBeat: secondsPerBeat
        )
        let alignedFirstBeatOffset = TrackTimingAnalysis.alignedPrincipalOffset(
            firstBeatOffset,
            phaseOffset: beatGridPhaseOffset,
            secondsPerBeat: secondsPerBeat
        )

        let markerDuration = max(track.duration, decodedAudio.duration)
        let markers = buildBeatMarkers(
            bpm: refinement.bpm,
            duration: markerDuration,
            phaseOffset: beatGridPhaseOffset,
            firstBeatOffset: alignedFirstBeatOffset
        )

        let phaseFitRatio = refinement.phaseFit?.inlierRatio ?? 0
        let combinedConfidence = max(
            0.1,
            min(
                1,
                (beatDetection.confidence * 0.75) + (phaseFitRatio * 0.25)
            )
        )

        let analysis = TrackTimingAnalysis(
            trackID: track.id,
            bpm: refinement.bpm,
            beatMarkers: markers,
            firstBeatOffset: alignedFirstBeatOffset,
            beatGridPhaseOffset: beatGridPhaseOffset,
            tempoConfidence: combinedConfidence,
            analysisMethod: .audioDetected
        )

        return ComputedAnalysis(
            analysis: analysis,
            diagnostics: baseDiagnostics
        )
    }

    private static func detectorInsufficiencyReason(
        detectorBeatFrames: [Int],
        hasRefinement: Bool,
        phaseFit: TrackTimingPhaseFitDiagnostics?
    ) -> TrackTimingFallbackReason? {
        guard detectorBeatFrames.count >= Self.minimumDetectorBeatFramesForPrimaryPath else {
            return .detectorBeatCountInsufficient
        }

        guard hasRefinement else {
            return .constGridUnresolved
        }

        guard let phaseFit else {
            return .phaseFitInsufficient
        }

        guard phaseFit.inlierRatio >= Self.minimumDetectorInlierRatioForPrimaryPath,
              phaseFit.medianResidualSeconds <= Self.maximumDetectorMedianResidualSecondsForPrimaryPath,
              phaseFit.maxResidualSeconds <= Self.maximumDetectorMaxResidualSecondsForPrimaryPath else {
            return .phaseFitInsufficient
        }

        return nil
    }

    private static func makeDiagnostics(
        path: TrackTimingAnalysisPath,
        fallbackReason: TrackTimingFallbackReason?,
        detection: TrackTimingRawBeatDetection,
        sampleRate: Double,
        phaseFit: TrackTimingPhaseFitDiagnostics?
    ) -> TrackTimingAnalysisDiagnostics {
        TrackTimingAnalysisDiagnostics(
            path: path,
            fallbackReason: fallbackReason,
            detectorBeatCount: detection.detectorBeatFrames.count,
            supportBeatCount: detection.supportBeatFrames.count,
            firstDetectorBeatSeconds: timingSeconds(
                firstFrame: detection.detectorBeatFrames.first,
                sampleRate: sampleRate
            ),
            firstSupportBeatSeconds: timingSeconds(
                firstFrame: detection.supportBeatFrames.first,
                sampleRate: sampleRate
            ),
            detectorPhaseFit: phaseFit,
            detectorConfidence: detection.confidence
        )
    }

    private static func timingSeconds(
        firstFrame: Int?,
        sampleRate: Double
    ) -> TimeInterval? {
        guard let firstFrame,
              sampleRate.isFinite,
              sampleRate > 0 else {
            return nil
        }
        return max(0, Double(firstFrame) / sampleRate)
    }

    private static func buildBeatMarkers(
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
}
