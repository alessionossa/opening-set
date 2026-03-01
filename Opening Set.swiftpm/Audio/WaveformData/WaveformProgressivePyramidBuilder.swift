import Foundation

struct WaveformProgressivePyramidBuilder: Sendable {
    private struct LevelState: Sendable {
        let levelIndex: Int
        let samplesPerBucket: Int
        let unitsPerBucket: Int
        let expectedBucketCount: Int

        var buckets: [WaveformEnvelopeSample]
        var pendingUnitCount: Int = 0
        var pendingMin: Float = .greatestFiniteMagnitude
        var pendingMax: Float = -.greatestFiniteMagnitude

        init(
            levelIndex: Int,
            samplesPerBucket: Int,
            unitsPerBucket: Int,
            expectedBucketCount: Int
        ) {
            self.levelIndex = levelIndex
            self.samplesPerBucket = samplesPerBucket
            self.unitsPerBucket = max(1, unitsPerBucket)
            self.expectedBucketCount = max(0, expectedBucketCount)
            self.buckets = []
            self.buckets.reserveCapacity(max(1, expectedBucketCount))
        }

        var completedBucketCount: Int {
            buckets.count
        }

        mutating func appendUnit(minAmplitude: Float, maxAmplitude: Float) -> WaveformEnvelopeSample? {
            let safeMin = minAmplitude.isFinite ? minAmplitude : 0
            let safeMax = maxAmplitude.isFinite ? maxAmplitude : 0

            if pendingUnitCount == 0 {
                pendingMin = safeMin
                pendingMax = safeMax
            } else {
                pendingMin = min(pendingMin, safeMin)
                pendingMax = max(pendingMax, safeMax)
            }

            pendingUnitCount += 1

            guard pendingUnitCount >= unitsPerBucket else {
                return nil
            }

            let bucket = WaveformEnvelopeSample(
                minAmplitude: pendingMin,
                maxAmplitude: pendingMax
            )
            pendingUnitCount = 0
            pendingMin = .greatestFiniteMagnitude
            pendingMax = -.greatestFiniteMagnitude

            guard buckets.count < expectedBucketCount else {
                return nil
            }

            buckets.append(bucket)
            return bucket
        }

        mutating func flushPendingBucket() -> WaveformEnvelopeSample? {
            guard pendingUnitCount > 0 else {
                return nil
            }

            let bucket = WaveformEnvelopeSample(
                minAmplitude: pendingMin,
                maxAmplitude: pendingMax
            )
            pendingUnitCount = 0
            pendingMin = .greatestFiniteMagnitude
            pendingMax = -.greatestFiniteMagnitude

            guard buckets.count < expectedBucketCount else {
                return nil
            }

            buckets.append(bucket)
            return bucket
        }
    }

    let trackID: Track.ID
    let sampleRate: Double
    let totalSampleCount: Int

    private var processedSampleCount: Int = 0
    private var levels: [LevelState]

    init(
        trackID: Track.ID,
        sampleRate: Double,
        totalSampleCount: Int,
        baseSamplesPerBucket: Int,
        downsampleFactor: Int,
        maxLevelCount: Int
    ) {
        self.trackID = trackID
        self.sampleRate = sampleRate
        self.totalSampleCount = max(0, totalSampleCount)

        let baseSamplesPerBucket = max(1, baseSamplesPerBucket)
        let downsampleFactor = max(2, downsampleFactor)
        let maxLevelCount = max(1, maxLevelCount)

        var resolvedLevels: [LevelState] = []
        var samplesPerBucket = baseSamplesPerBucket
        var expectedBucketCount = Self.expectedBucketCount(
            sampleCount: self.totalSampleCount,
            samplesPerBucket: samplesPerBucket
        )

        resolvedLevels.append(
            LevelState(
                levelIndex: 0,
                samplesPerBucket: samplesPerBucket,
                unitsPerBucket: baseSamplesPerBucket,
                expectedBucketCount: expectedBucketCount
            )
        )

        if expectedBucketCount > 1 {
            for levelIndex in 1..<maxLevelCount {
                samplesPerBucket *= downsampleFactor
                expectedBucketCount = Int(
                    ceil(Double(expectedBucketCount) / Double(downsampleFactor))
                )

                resolvedLevels.append(
                    LevelState(
                        levelIndex: levelIndex,
                        samplesPerBucket: samplesPerBucket,
                        unitsPerBucket: downsampleFactor,
                        expectedBucketCount: expectedBucketCount
                    )
                )

                if expectedBucketCount <= 1 {
                    break
                }
            }
        }

        self.levels = resolvedLevels
    }

    var completedSampleCount: Int {
        min(max(0, processedSampleCount), totalSampleCount)
    }

    var completionFraction: Double {
        guard totalSampleCount > 0 else {
            return 0
        }

        return Double(completedSampleCount) / Double(totalSampleCount)
    }

    var baseCompletedBucketCount: Int {
        levels.first?.completedBucketCount ?? 0
    }

    mutating func append(samples: [Float]) {
        guard !samples.isEmpty else {
            return
        }

        for sample in samples {
            if processedSampleCount >= totalSampleCount {
                break
            }

            processedSampleCount += 1
            appendLevelZero(sample: sample)
        }
    }

    mutating func finish() -> WaveformDataPyramid {
        for levelIndex in levels.indices {
            if let flushed = levels[levelIndex].flushPendingBucket() {
                propagate(bucket: flushed, fromLevelIndex: levelIndex + 1)
            }
        }

        if processedSampleCount < totalSampleCount {
            processedSampleCount = totalSampleCount
        }

        return snapshot()
    }

    func snapshot() -> WaveformDataPyramid {
        WaveformDataPyramid(
            trackID: trackID,
            sampleRate: sampleRate,
            totalSampleCount: totalSampleCount,
            levels: levels.map { level in
                WaveformPyramidLevel(
                    levelIndex: level.levelIndex,
                    samplesPerBucket: level.samplesPerBucket,
                    buckets: level.buckets
                )
            }
        )
    }

    private mutating func appendLevelZero(sample: Float) {
        guard let bucket = levels[0].appendUnit(
            minAmplitude: sample,
            maxAmplitude: sample
        ) else {
            return
        }

        propagate(bucket: bucket, fromLevelIndex: 1)
    }

    private mutating func propagate(
        bucket: WaveformEnvelopeSample,
        fromLevelIndex levelIndex: Int
    ) {
        guard levelIndex < levels.count else {
            return
        }

        guard let nextBucket = levels[levelIndex].appendUnit(
            minAmplitude: bucket.minAmplitude,
            maxAmplitude: bucket.maxAmplitude
        ) else {
            return
        }

        propagate(bucket: nextBucket, fromLevelIndex: levelIndex + 1)
    }

    private static func expectedBucketCount(sampleCount: Int, samplesPerBucket: Int) -> Int {
        guard sampleCount > 0 else {
            return 0
        }

        return Int(
            ceil(Double(sampleCount) / Double(max(1, samplesPerBucket)))
        )
    }
}
