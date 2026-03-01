import Foundation

struct WaveformMetalRenderSource: Sendable {
    struct LevelMetadata: Sendable, Equatable, Hashable {
        var levelIndex: Int
        var samplesPerBucket: Int
        var totalBucketCount: Int
        var availableBucketCount: Int
        var stableSignature: UInt64
    }

    struct Level: Sendable {
        var levelIndex: Int
        var samplesPerBucket: Int
        var totalBucketCount: Int
        var minAmplitudes: [Float]
        var maxAmplitudes: [Float]
        var stableSignature: UInt64

        var availableBucketCount: Int {
            min(minAmplitudes.count, maxAmplitudes.count)
        }

        var metadata: LevelMetadata {
            LevelMetadata(
                levelIndex: levelIndex,
                samplesPerBucket: samplesPerBucket,
                totalBucketCount: totalBucketCount,
                availableBucketCount: availableBucketCount,
                stableSignature: stableSignature
            )
        }
    }

    var trackID: Track.ID
    var sampleRate: Double
    var totalSampleCount: Int
    var completedSampleCount: Int
    var isFinal: Bool
    var levels: [Level]

    init(
        pyramid: WaveformDataPyramid,
        completedSampleCount: Int? = nil,
        isFinal: Bool = true
    ) {
        self.trackID = pyramid.trackID
        self.sampleRate = pyramid.sampleRate
        self.totalSampleCount = pyramid.totalSampleCount
        self.completedSampleCount = min(
            max(0, completedSampleCount ?? pyramid.totalSampleCount),
            pyramid.totalSampleCount
        )
        self.isFinal = isFinal
        self.levels = pyramid.levels.map { level in
            let minAmplitudes = level.buckets.map(\.minAmplitude)
            let maxAmplitudes = level.buckets.map(\.maxAmplitude)
            let stableSignature = Self.makeLevelSignature(
                levelIndex: level.levelIndex,
                samplesPerBucket: level.samplesPerBucket,
                totalBucketCount: Self.expectedBucketCount(
                    totalSampleCount: pyramid.totalSampleCount,
                    samplesPerBucket: level.samplesPerBucket
                )
            )
            let totalBucketCount = Self.expectedBucketCount(
                totalSampleCount: pyramid.totalSampleCount,
                samplesPerBucket: level.samplesPerBucket
            )
            return Level(
                levelIndex: level.levelIndex,
                samplesPerBucket: level.samplesPerBucket,
                totalBucketCount: totalBucketCount,
                minAmplitudes: minAmplitudes,
                maxAmplitudes: maxAmplitudes,
                stableSignature: stableSignature
            )
        }
    }

    var duration: TimeInterval {
        guard sampleRate.isFinite, sampleRate > 0 else {
            return 0
        }

        return Double(totalSampleCount) / sampleRate
    }

    var cacheKey: String {
        let structureSignature = levels
            .map { "\($0.levelIndex):\($0.samplesPerBucket):\($0.totalBucketCount):\($0.stableSignature)" }
            .joined(separator: "|")

        return "\(trackID.rawValue)|\(sampleRate.bitPattern)|\(totalSampleCount)|\(structureSignature)"
    }

    var levelMetadata: [LevelMetadata] {
        levels.map(\.metadata)
    }

    var completionFraction: Double {
        guard totalSampleCount > 0 else {
            return isFinal ? 1 : 0
        }
        return Double(completedSampleCount) / Double(totalSampleCount)
    }

    var stableBufferSignature: UInt64 {
        var hash = StableHash64()
        hash.combine(trackID.rawValue)
        hash.combine(sampleRate.bitPattern)
        hash.combine(UInt64(totalSampleCount))

        for metadata in levelMetadata {
            hash.combine(UInt64(metadata.levelIndex))
            hash.combine(UInt64(metadata.samplesPerBucket))
            hash.combine(UInt64(metadata.totalBucketCount))
            hash.combine(metadata.stableSignature)
        }

        return hash.value
    }

    var progressSignature: UInt64 {
        var hash = StableHash64()
        hash.combine(UInt64(completedSampleCount))
        hash.combine(isFinal ? 1 : 0)

        for metadata in levelMetadata {
            hash.combine(UInt64(metadata.availableBucketCount))
        }

        return hash.value
    }

    func bestLevelIndex(windowDuration: TimeInterval, targetBucketCount: Int) -> Int {
        guard !levels.isEmpty else {
            return 0
        }

        let candidates = levels.enumerated().filter { $0.element.availableBucketCount > 0 }
        guard let firstCandidate = candidates.first else {
            return 0
        }

        let clampedTarget = max(1, targetBucketCount)
        let safeWindowDuration = max(0.001, windowDuration)
        let requestedSampleCount = max(1, Int((safeWindowDuration * sampleRate).rounded(.up)))

        var candidate = firstCandidate.offset

        for (index, level) in candidates {
            let bucketsInWindow = Int(ceil(Double(requestedSampleCount) / Double(max(1, level.samplesPerBucket))))
            if bucketsInWindow >= clampedTarget {
                candidate = index
            } else {
                break
            }
        }

        return min(max(0, candidate), levels.count - 1)
    }

    private static func makeLevelSignature(
        levelIndex: Int,
        samplesPerBucket: Int,
        totalBucketCount: Int
    ) -> UInt64 {
        var hash = StableHash64()
        hash.combine(UInt64(levelIndex))
        hash.combine(UInt64(samplesPerBucket))
        hash.combine(UInt64(max(0, totalBucketCount)))

        return hash.value
    }

    private static func expectedBucketCount(
        totalSampleCount: Int,
        samplesPerBucket: Int
    ) -> Int {
        guard totalSampleCount > 0 else {
            return 0
        }

        return Int(
            ceil(
                Double(totalSampleCount) /
                    Double(max(1, samplesPerBucket))
            )
        )
    }
}

extension WaveformMetalRenderSource: Equatable {
    static func == (lhs: WaveformMetalRenderSource, rhs: WaveformMetalRenderSource) -> Bool {
        lhs.cacheKey == rhs.cacheKey
            && lhs.progressSignature == rhs.progressSignature
    }
}

// Lightweight deterministic hash for waveform cache/signature keys.
// This is FNV-1a 64-bit style mixing over explicit bytes (not cryptographic).
private struct StableHash64 {
    // 64-bit FNV-1a offset basis.
    private static let offsetBasis: UInt64 = 0xcbf29ce484222325
    // 64-bit FNV-1a prime multiplier.
    private static let prime: UInt64 = 0x00000100000001B3

    private(set) var value: UInt64 = offsetBasis

    // Mixes a UInt64 as 8 explicit bytes so results stay stable across platforms.
    mutating func combine(_ value: UInt64) {
        var local = value
        for _ in 0..<8 {
            let byte = local & 0xff
            self.value ^= byte
            self.value &*= Self.prime
            local >>= 8
        }
    }

    mutating func combine(_ value: String) {
        for byte in value.utf8 {
            self.value ^= UInt64(byte)
            self.value &*= Self.prime
        }
    }
}
