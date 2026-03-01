import Foundation

actor FixtureWaveformDataService: WaveformDataAnalyzing {
    private let pyramidBuilder: any WaveformPyramidBuilding
    private var storageByTrackID: [Track.ID: WaveformDataPyramid] = [:]

    init(pyramidBuilder: any WaveformPyramidBuilding = DefaultWaveformPyramidBuilder()) {
        self.pyramidBuilder = pyramidBuilder
    }

    func pyramid(for track: Track) async throws -> WaveformDataOutcome {
        if let cached = storageByTrackID[track.id] {
            return WaveformDataOutcome(pyramid: cached, source: .cache)
        }

        let fixtureSamples = makeFixtureSamples(for: track)
        let pyramid = try pyramidBuilder.build(trackID: track.id, decodedSamples: fixtureSamples)
        storageByTrackID[track.id] = pyramid

        return WaveformDataOutcome(pyramid: pyramid, source: .computed)
    }

    func progressivePyramid(
        for track: Track
    ) async -> AsyncThrowingStream<WaveformProgressivePyramidSnapshot, Error> {
        AsyncThrowingStream { continuation in
            let task = Task(priority: .utility) {
                do {
                    try await self.emitProgressivePyramid(for: track, continuation: continuation)
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }

            continuation.onTermination = { @Sendable _ in
                task.cancel()
            }
        }
    }

    func cachedPyramid(for track: Track) async -> WaveformDataPyramid? {
        storageByTrackID[track.id]
    }

    func window(
        for track: Track,
        timelineRange: WaveformTimelineRange,
        targetBucketCount: Int,
        levelIndex: Int?
    ) async throws -> WaveformWindowSlice {
        let pyramid = try await pyramid(for: track).pyramid
        return pyramid.window(
            timelineRange: timelineRange,
            targetBucketCount: targetBucketCount,
            levelIndex: levelIndex
        )
    }

    func window(
        for track: Track,
        sampleRange: WaveformSampleRange,
        targetBucketCount: Int,
        levelIndex: Int?
    ) async throws -> WaveformWindowSlice {
        let pyramid = try await pyramid(for: track).pyramid
        return pyramid.window(
            sampleRange: sampleRange,
            targetBucketCount: targetBucketCount,
            levelIndex: levelIndex
        )
    }

    func mapBeatMarkers(
        _ beatMarkers: [BeatGridMarker],
        for track: Track,
        levelIndex: Int?,
        targetBucketCount: Int?
    ) async throws -> [WaveformBeatMarkerIndex] {
        let pyramid = try await pyramid(for: track).pyramid
        return pyramid.mapBeatMarkers(
            beatMarkers,
            levelIndex: levelIndex,
            targetBucketCount: targetBucketCount
        )
    }

    func mapBeatMarkers(
        from analysis: TrackTimingAnalysis,
        for track: Track,
        timelineRange: WaveformTimelineRange?,
        includeNeighboringBeats: Bool,
        levelIndex: Int?,
        targetBucketCount: Int?
    ) async throws -> [WaveformBeatMarkerIndex] {
        let pyramid = try await pyramid(for: track).pyramid
        return pyramid.mapBeatMarkers(
            from: analysis,
            timelineRange: timelineRange,
            includeNeighboringBeats: includeNeighboringBeats,
            levelIndex: levelIndex,
            targetBucketCount: targetBucketCount
        )
    }

    func performanceReport() async -> WaveformPerformanceReport {
        WaveformPerformanceReport(statsByOperation: [:])
    }

    private func emitProgressivePyramid(
        for track: Track,
        continuation: AsyncThrowingStream<WaveformProgressivePyramidSnapshot, Error>.Continuation
    ) async throws {
        if let cached = storageByTrackID[track.id] {
            continuation.yield(
                WaveformProgressivePyramidSnapshot(
                    pyramid: cached,
                    source: .cache,
                    completedSampleCount: cached.totalSampleCount,
                    totalSampleCount: cached.totalSampleCount,
                    isFinal: true
                )
            )
            return
        }

        let fixtureSamples = makeFixtureSamples(for: track)
        let pyramid = try pyramidBuilder.build(trackID: track.id, decodedSamples: fixtureSamples)
        storageByTrackID[track.id] = pyramid

        let totalSampleCount = max(1, pyramid.totalSampleCount)
        let progressFractions: [Double] = [0.18, 0.42, 0.68, 1.0]

        for fraction in progressFractions {
            try Task.checkCancellation()
            let completedSampleCount = min(
                totalSampleCount,
                max(1, Int((Double(totalSampleCount) * fraction).rounded(.down)))
            )
            let isFinal = fraction >= 1
            let snapshotPyramid = isFinal
                ? pyramid
                : progressiveSnapshot(
                    from: pyramid,
                    completedSampleCount: completedSampleCount
                )

            continuation.yield(
                WaveformProgressivePyramidSnapshot(
                    pyramid: snapshotPyramid,
                    source: .computed,
                    completedSampleCount: isFinal ? totalSampleCount : completedSampleCount,
                    totalSampleCount: totalSampleCount,
                    isFinal: isFinal
                )
            )
            await Task.yield()
        }
    }

    private func makeFixtureSamples(for track: Track) -> DecodedWaveformSamples {
        let sampleRate = 100.0
        let totalSamples = max(1, Int((max(1, track.duration) * sampleRate).rounded(.toNearestOrAwayFromZero)))

        let samples: [Float] = (0..<totalSamples).map { index in
            let t = Double(index) / sampleRate
            let primary = sin(t * 2 * .pi * 1.75)
            let secondary = sin(t * 2 * .pi * 0.25) * 0.35
            return Float(primary * 0.6 + secondary)
        }

        return DecodedWaveformSamples(sampleRate: sampleRate, samples: samples)
    }

    private func progressiveSnapshot(
        from fullPyramid: WaveformDataPyramid,
        completedSampleCount: Int
    ) -> WaveformDataPyramid {
        let completedSampleCount = max(0, min(completedSampleCount, fullPyramid.totalSampleCount))

        let levels = fullPyramid.levels.map { level in
            let completedBucketCount: Int
            if completedSampleCount <= 0 {
                completedBucketCount = 0
            } else {
                completedBucketCount = min(
                    level.bucketCount,
                    Int(
                        ceil(
                            Double(completedSampleCount) /
                                Double(max(1, level.samplesPerBucket))
                        )
                    )
                )
            }

            return WaveformPyramidLevel(
                levelIndex: level.levelIndex,
                samplesPerBucket: level.samplesPerBucket,
                buckets: Array(level.buckets.prefix(completedBucketCount))
            )
        }

        return WaveformDataPyramid(
            trackID: fullPyramid.trackID,
            sampleRate: fullPyramid.sampleRate,
            totalSampleCount: fullPyramid.totalSampleCount,
            levels: levels
        )
    }
}
