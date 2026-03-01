import Foundation

struct WaveformEnvelopeSample: Codable, Equatable, Hashable, Sendable {
    var minAmplitude: Float
    var maxAmplitude: Float

    init(minAmplitude: Float, maxAmplitude: Float) {
        let safeMin = minAmplitude.isFinite ? minAmplitude : 0
        let safeMax = maxAmplitude.isFinite ? maxAmplitude : 0

        if safeMin <= safeMax {
            self.minAmplitude = safeMin
            self.maxAmplitude = safeMax
        } else {
            self.minAmplitude = safeMax
            self.maxAmplitude = safeMin
        }
    }

    var magnitude: Float {
        max(abs(minAmplitude), abs(maxAmplitude))
    }
}

struct WaveformSampleRange: Codable, Equatable, Hashable, Sendable {
    var startIndex: Int
    var sampleCount: Int

    init(startIndex: Int, sampleCount: Int) {
        self.startIndex = max(0, startIndex)
        self.sampleCount = max(0, sampleCount)
    }

    var endIndex: Int {
        startIndex + sampleCount
    }
}

struct WaveformTimelineRange: Codable, Equatable, Hashable, Sendable {
    var startTime: TimeInterval
    var duration: TimeInterval

    init(startTime: TimeInterval, duration: TimeInterval) {
        self.startTime = max(0, startTime)
        self.duration = max(0, duration)
    }

    var endTime: TimeInterval {
        startTime + duration
    }
}

struct WaveformPyramidLevel: Codable, Equatable, Hashable, Sendable {
    var levelIndex: Int
    var samplesPerBucket: Int
    var buckets: [WaveformEnvelopeSample]

    init(levelIndex: Int, samplesPerBucket: Int, buckets: [WaveformEnvelopeSample]) {
        self.levelIndex = max(0, levelIndex)
        self.samplesPerBucket = max(1, samplesPerBucket)
        self.buckets = buckets
    }

    var bucketCount: Int {
        buckets.count
    }
}

struct DecodedWaveformSamples: Equatable, Sendable {
    var sampleRate: Double
    var samples: [Float]

    init(sampleRate: Double, samples: [Float]) {
        self.sampleRate = sampleRate
        self.samples = samples
    }
}

struct WaveformWindowSlice: Equatable, Sendable {
    var levelIndex: Int
    var samplesPerBucket: Int
    var firstBucketIndex: Int
    var buckets: [WaveformEnvelopeSample]
    var requestedSampleRange: WaveformSampleRange
    var resolvedSampleRange: WaveformSampleRange
    var resolvedTimelineRange: WaveformTimelineRange
}

struct WaveformBeatMarkerIndex: Equatable, Hashable, Sendable {
    var beatIndex: Int
    var time: TimeInterval
    var sampleIndex: Int
    var bucketIndex: Int
    var isDownbeat: Bool
    var isPhraseBoundary: Bool
}

struct WaveformDataPyramid: Equatable, Sendable {
    var trackID: Track.ID
    var sampleRate: Double
    var totalSampleCount: Int
    var levels: [WaveformPyramidLevel]

    init(trackID: Track.ID, sampleRate: Double, totalSampleCount: Int, levels: [WaveformPyramidLevel]) {
        self.trackID = trackID
        self.sampleRate = sampleRate
        self.totalSampleCount = max(0, totalSampleCount)
        self.levels = levels.sorted { $0.levelIndex < $1.levelIndex }
    }

    var duration: TimeInterval {
        guard sampleRate.isFinite, sampleRate > 0 else {
            return 0
        }

        return Double(totalSampleCount) / sampleRate
    }

    func sampleIndex(at time: TimeInterval) -> Int {
        guard totalSampleCount > 0 else {
            return 0
        }

        let clampedTime = min(max(0, time), duration)
        let index = Int((clampedTime * sampleRate).rounded(.down))
        return min(max(0, index), totalSampleCount - 1)
    }

    func sampleRange(for timelineRange: WaveformTimelineRange) -> WaveformSampleRange {
        guard totalSampleCount > 0 else {
            return WaveformSampleRange(startIndex: 0, sampleCount: 0)
        }

        let clampedStart = min(max(0, timelineRange.startTime), duration)
        let clampedEnd = min(max(clampedStart, timelineRange.endTime), duration)

        let startSampleIndex = min(totalSampleCount - 1, Int((clampedStart * sampleRate).rounded(.down)))
        let endSampleIndex = min(
            totalSampleCount,
            max(startSampleIndex + 1, Int((clampedEnd * sampleRate).rounded(.up)))
        )

        return WaveformSampleRange(
            startIndex: startSampleIndex,
            sampleCount: endSampleIndex - startSampleIndex
        )
    }

    func window(
        timelineRange: WaveformTimelineRange,
        targetBucketCount: Int,
        levelIndex: Int? = nil
    ) -> WaveformWindowSlice {
        let requestedSampleRange = sampleRange(for: timelineRange)
        return window(
            sampleRange: requestedSampleRange,
            targetBucketCount: targetBucketCount,
            levelIndex: levelIndex
        )
    }

    func window(
        sampleRange: WaveformSampleRange,
        targetBucketCount: Int,
        levelIndex: Int? = nil
    ) -> WaveformWindowSlice {
        guard totalSampleCount > 0, !levels.isEmpty else {
            return WaveformWindowSlice(
                levelIndex: 0,
                samplesPerBucket: 1,
                firstBucketIndex: 0,
                buckets: [],
                requestedSampleRange: sampleRange,
                resolvedSampleRange: WaveformSampleRange(startIndex: 0, sampleCount: 0),
                resolvedTimelineRange: WaveformTimelineRange(startTime: 0, duration: 0)
            )
        }

        let requestedSampleRange = normalized(sampleRange)
        let resolvedLevelIndex = bestLevelIndex(
            requestedSampleRange: requestedSampleRange,
            targetBucketCount: targetBucketCount,
            preferredLevelIndex: levelIndex
        )
        let level = levels[resolvedLevelIndex]
        let samplesPerBucket = level.samplesPerBucket

        let bucketStart = min(level.bucketCount, max(0, requestedSampleRange.startIndex / samplesPerBucket))
        let bucketEnd = min(
            level.bucketCount,
            max(bucketStart + 1, Int(ceil(Double(requestedSampleRange.endIndex) / Double(samplesPerBucket))))
        )

        let bucketSlice: [WaveformEnvelopeSample]
        if bucketStart < bucketEnd {
            bucketSlice = Array(level.buckets[bucketStart..<bucketEnd])
        } else {
            bucketSlice = []
        }

        let resolvedStartSample = min(totalSampleCount - 1, bucketStart * samplesPerBucket)
        let resolvedEndSample = min(
            totalSampleCount,
            max(resolvedStartSample + 1, bucketEnd * samplesPerBucket)
        )
        let resolvedSampleRange = WaveformSampleRange(
            startIndex: resolvedStartSample,
            sampleCount: resolvedEndSample - resolvedStartSample
        )
        let safeSampleRate = max(sampleRate, .leastNonzeroMagnitude)

        let resolvedTimelineRange = WaveformTimelineRange(
            startTime: Double(resolvedSampleRange.startIndex) / safeSampleRate,
            duration: Double(resolvedSampleRange.sampleCount) / safeSampleRate
        )

        return WaveformWindowSlice(
            levelIndex: resolvedLevelIndex,
            samplesPerBucket: samplesPerBucket,
            firstBucketIndex: bucketStart,
            buckets: bucketSlice,
            requestedSampleRange: requestedSampleRange,
            resolvedSampleRange: resolvedSampleRange,
            resolvedTimelineRange: resolvedTimelineRange
        )
    }

    func mapBeatMarkers(
        _ beatMarkers: [BeatGridMarker],
        levelIndex: Int? = nil,
        targetBucketCount: Int? = nil
    ) -> [WaveformBeatMarkerIndex] {
        guard !levels.isEmpty else {
            return []
        }

        let resolvedLevelIndex: Int
        if let levelIndex {
            resolvedLevelIndex = min(max(0, levelIndex), levels.count - 1)
        } else if let targetBucketCount {
            let fullRange = WaveformSampleRange(startIndex: 0, sampleCount: max(1, totalSampleCount))
            resolvedLevelIndex = bestLevelIndex(
                requestedSampleRange: fullRange,
                targetBucketCount: targetBucketCount,
                preferredLevelIndex: nil
            )
        } else {
            resolvedLevelIndex = 0
        }

        let level = levels[resolvedLevelIndex]

        return beatMarkers
            .sorted { $0.index < $1.index }
            .map { marker in
                let sampleIndex = sampleIndex(at: marker.time)
                let bucketIndex: Int
                if level.bucketCount > 0 {
                    bucketIndex = min(level.bucketCount - 1, sampleIndex / level.samplesPerBucket)
                } else {
                    bucketIndex = 0
                }

                return WaveformBeatMarkerIndex(
                    beatIndex: marker.index,
                    time: marker.time,
                    sampleIndex: sampleIndex,
                    bucketIndex: bucketIndex,
                    isDownbeat: marker.isDownbeat,
                    isPhraseBoundary: marker.isPhraseBoundary
                )
            }
    }

    func mapBeatMarkers(
        from analysis: TrackTimingAnalysis,
        timelineRange: WaveformTimelineRange? = nil,
        includeNeighboringBeats: Bool = true,
        levelIndex: Int? = nil,
        targetBucketCount: Int? = nil
    ) -> [WaveformBeatMarkerIndex] {
        let markers: [BeatGridMarker]
        if let timelineRange {
            markers = analysis.projectedBeatMarkers(
                in: timelineRange.startTime,
                duration: timelineRange.duration,
                includeNeighboringBeats: includeNeighboringBeats
            )
        } else {
            markers = analysis.projectedBeatMarkers(
                in: 0,
                duration: duration,
                includeNeighboringBeats: false,
                maxMarkerCount: 32_000
            )
        }

        return mapBeatMarkers(
            markers,
            levelIndex: levelIndex,
            targetBucketCount: targetBucketCount
        )
    }

    private func normalized(_ sampleRange: WaveformSampleRange) -> WaveformSampleRange {
        guard totalSampleCount > 0 else {
            return WaveformSampleRange(startIndex: 0, sampleCount: 0)
        }

        let clampedStart = min(max(0, sampleRange.startIndex), totalSampleCount - 1)
        let clampedEnd = min(
            totalSampleCount,
            max(clampedStart + 1, sampleRange.endIndex)
        )

        return WaveformSampleRange(
            startIndex: clampedStart,
            sampleCount: clampedEnd - clampedStart
        )
    }

    private func bestLevelIndex(
        requestedSampleRange: WaveformSampleRange,
        targetBucketCount: Int,
        preferredLevelIndex: Int?
    ) -> Int {
        guard !levels.isEmpty else {
            return 0
        }

        if let preferredLevelIndex {
            return min(max(0, preferredLevelIndex), levels.count - 1)
        }

        let targetBucketCount = max(1, targetBucketCount)
        var candidateIndex = 0

        for (index, level) in levels.enumerated() {
            let bucketCountInRange = bucketCount(
                sampleCount: requestedSampleRange.sampleCount,
                samplesPerBucket: level.samplesPerBucket
            )

            if bucketCountInRange >= targetBucketCount {
                candidateIndex = index
            } else {
                break
            }
        }

        return min(max(0, candidateIndex), levels.count - 1)
    }

    private func bucketCount(sampleCount: Int, samplesPerBucket: Int) -> Int {
        guard sampleCount > 0 else {
            return 0
        }

        return Int(ceil(Double(sampleCount) / Double(max(1, samplesPerBucket))))
    }
}

enum WaveformPyramidBuilderError: Error, LocalizedError, Equatable, Sendable {
    case invalidSampleRate(trackID: Track.ID, sampleRate: Double)
    case emptySamples(trackID: Track.ID)

    var errorDescription: String? {
        switch self {
        case .invalidSampleRate(let trackID, let sampleRate):
            return "Track \(trackID.rawValue) produced invalid sample rate \(sampleRate.formatted())."
        case .emptySamples(let trackID):
            return "Track \(trackID.rawValue) produced no decoded waveform samples."
        }
    }
}

protocol WaveformPyramidBuilding: Sendable {
    func build(trackID: Track.ID, decodedSamples: DecodedWaveformSamples) throws -> WaveformDataPyramid
}

struct DefaultWaveformPyramidBuilder: WaveformPyramidBuilding {
    private let baseSamplesPerBucket: Int
    private let downsampleFactor: Int
    private let maxLevelCount: Int

    init(
        baseSamplesPerBucket: Int = 128,
        downsampleFactor: Int = 2,
        maxLevelCount: Int = 12
    ) {
        self.baseSamplesPerBucket = max(1, baseSamplesPerBucket)
        self.downsampleFactor = max(2, downsampleFactor)
        self.maxLevelCount = max(1, maxLevelCount)
    }

    func build(trackID: Track.ID, decodedSamples: DecodedWaveformSamples) throws -> WaveformDataPyramid {
        guard decodedSamples.sampleRate.isFinite, decodedSamples.sampleRate > 0 else {
            throw WaveformPyramidBuilderError.invalidSampleRate(
                trackID: trackID,
                sampleRate: decodedSamples.sampleRate
            )
        }

        guard !decodedSamples.samples.isEmpty else {
            throw WaveformPyramidBuilderError.emptySamples(trackID: trackID)
        }

        var levels: [WaveformPyramidLevel] = []
        levels.reserveCapacity(maxLevelCount)

        let sanitizedSamples = decodedSamples.samples.map { sample -> Float in
            sample.isFinite ? sample : 0
        }

        let baseBuckets = buildLevelBuckets(
            fromSamples: sanitizedSamples,
            samplesPerBucket: baseSamplesPerBucket
        )
        levels.append(
            WaveformPyramidLevel(
                levelIndex: 0,
                samplesPerBucket: baseSamplesPerBucket,
                buckets: baseBuckets
            )
        )

        while levels.count < maxLevelCount {
            guard let previousLevel = levels.last, previousLevel.bucketCount > 1 else {
                break
            }

            let nextBuckets = downsample(previousLevel.buckets)
            let nextSamplesPerBucket = previousLevel.samplesPerBucket * downsampleFactor

            levels.append(
                WaveformPyramidLevel(
                    levelIndex: previousLevel.levelIndex + 1,
                    samplesPerBucket: nextSamplesPerBucket,
                    buckets: nextBuckets
                )
            )
        }

        return WaveformDataPyramid(
            trackID: trackID,
            sampleRate: decodedSamples.sampleRate,
            totalSampleCount: sanitizedSamples.count,
            levels: levels
        )
    }

    private func buildLevelBuckets(
        fromSamples samples: [Float],
        samplesPerBucket: Int
    ) -> [WaveformEnvelopeSample] {
        guard !samples.isEmpty else {
            return []
        }

        var buckets: [WaveformEnvelopeSample] = []
        buckets.reserveCapacity(Int(ceil(Double(samples.count) / Double(samplesPerBucket))))

        for startIndex in stride(from: 0, to: samples.count, by: samplesPerBucket) {
            let endIndex = min(samples.count, startIndex + samplesPerBucket)
            var minAmplitude = Float.greatestFiniteMagnitude
            var maxAmplitude = -Float.greatestFiniteMagnitude

            for index in startIndex..<endIndex {
                let sample = samples[index]
                minAmplitude = min(minAmplitude, sample)
                maxAmplitude = max(maxAmplitude, sample)
            }

            buckets.append(
                WaveformEnvelopeSample(
                    minAmplitude: minAmplitude,
                    maxAmplitude: maxAmplitude
                )
            )
        }

        return buckets
    }

    private func downsample(_ previousBuckets: [WaveformEnvelopeSample]) -> [WaveformEnvelopeSample] {
        guard !previousBuckets.isEmpty else {
            return []
        }

        var nextBuckets: [WaveformEnvelopeSample] = []
        nextBuckets.reserveCapacity(Int(ceil(Double(previousBuckets.count) / Double(downsampleFactor))))

        for startIndex in stride(from: 0, to: previousBuckets.count, by: downsampleFactor) {
            let endIndex = min(previousBuckets.count, startIndex + downsampleFactor)

            var minAmplitude = Float.greatestFiniteMagnitude
            var maxAmplitude = -Float.greatestFiniteMagnitude

            for index in startIndex..<endIndex {
                let bucket = previousBuckets[index]
                minAmplitude = min(minAmplitude, bucket.minAmplitude)
                maxAmplitude = max(maxAmplitude, bucket.maxAmplitude)
            }

            nextBuckets.append(
                WaveformEnvelopeSample(
                    minAmplitude: minAmplitude,
                    maxAmplitude: maxAmplitude
                )
            )
        }

        return nextBuckets
    }
}

extension DefaultWaveformPyramidBuilder {
    var progressiveBaseSamplesPerBucket: Int {
        baseSamplesPerBucket
    }

    var progressiveDownsampleFactor: Int {
        downsampleFactor
    }

    var progressiveMaxLevelCount: Int {
        maxLevelCount
    }
}
