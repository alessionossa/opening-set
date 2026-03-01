import Foundation
import Metal

struct WaveformMetalLevelDescriptor: Equatable, Hashable, Sendable {
    var levelIndex: Int
    var samplesPerBucket: Int
    var bucketCapacity: Int
    var stableSignature: UInt64
}

struct WaveformMetalResourceDescriptor: Equatable, Hashable, Sendable {
    var cacheKey: String
    var stableSignature: UInt64
    var duration: TimeInterval
    var sampleRate: Double
    var levels: [WaveformMetalLevelDescriptor]
    var estimatedBytes: Int
}

protocol WaveformMetalResourcePayload: AnyObject, Sendable {
    var descriptor: WaveformMetalResourceDescriptor { get }
}

final class WaveformMetalSharedLevelBuffers: @unchecked Sendable {
    let descriptor: WaveformMetalLevelDescriptor
    let minBuffer: MTLBuffer
    let maxBuffer: MTLBuffer
    var completedBucketCount: Int

    init(
        descriptor: WaveformMetalLevelDescriptor,
        minBuffer: MTLBuffer,
        maxBuffer: MTLBuffer,
        completedBucketCount: Int
    ) {
        self.descriptor = descriptor
        self.minBuffer = minBuffer
        self.maxBuffer = maxBuffer
        self.completedBucketCount = max(0, min(completedBucketCount, descriptor.bucketCapacity))
    }
}

final class WaveformMetalSharedResource: @unchecked Sendable, WaveformMetalResourcePayload {
    let descriptor: WaveformMetalResourceDescriptor
    let levels: [WaveformMetalSharedLevelBuffers]

    init(
        descriptor: WaveformMetalResourceDescriptor,
        levels: [WaveformMetalSharedLevelBuffers]
    ) {
        self.descriptor = descriptor
        self.levels = levels
    }
}

struct WaveformMetalResourceCacheReport: Equatable, Sendable {
    var entryCount: Int
    var totalBytes: Int
    var memoryBudgetBytes: Int
    var cacheHitCount: Int
    var cacheMissCount: Int
    var evictionCount: Int
    var bufferUploadCount: Int
}

actor WaveformMetalResourceCache {
    private struct Entry {
        var payload: any WaveformMetalResourcePayload
        var lastAccessTick: UInt64
    }

    private var entries: [String: Entry] = [:]
    private var accessTick: UInt64 = 0

    private var totalBytes: Int = 0
    private var memoryBudgetBytes: Int

    private var cacheHitCount: Int = 0
    private var cacheMissCount: Int = 0
    private var evictionCount: Int = 0
    private var bufferUploadCount: Int = 0

    init(memoryBudgetBytes: Int = 96 * 1_024 * 1_024) {
        self.memoryBudgetBytes = max(4 * 1_024 * 1_024, memoryBudgetBytes)
    }

    func payload(for source: WaveformMetalRenderSource) -> (any WaveformMetalResourcePayload)? {
        guard let entry = entries[source.cacheKey] else {
            cacheMissCount += 1
            return nil
        }

        guard entry.payload.descriptor.stableSignature == source.stableBufferSignature else {
            removeEntry(for: source.cacheKey)
            cacheMissCount += 1
            return nil
        }

        cacheHitCount += 1
        return markAccess(for: source.cacheKey)?.payload
    }

    func payload(for cacheKey: String) -> (any WaveformMetalResourcePayload)? {
        guard entries[cacheKey] != nil else {
            cacheMissCount += 1
            return nil
        }

        cacheHitCount += 1
        return markAccess(for: cacheKey)?.payload
    }

    func store(_ payload: any WaveformMetalResourcePayload) {
        let key = payload.descriptor.cacheKey

        if let existing = entries[key],
           existing.payload.descriptor.stableSignature == payload.descriptor.stableSignature {
            _ = markAccess(for: key)
            return
        }

        if entries[key] != nil {
            removeEntry(for: key)
        }

        accessTick &+= 1
        entries[key] = Entry(payload: payload, lastAccessTick: accessTick)
        totalBytes += max(0, payload.descriptor.estimatedBytes)
        bufferUploadCount += 1
        evictIfNeeded()
    }

    func trim(to memoryBudgetBytes: Int) {
        self.memoryBudgetBytes = max(4 * 1_024 * 1_024, memoryBudgetBytes)
        evictIfNeeded()
    }

    func purge() {
        entries.removeAll(keepingCapacity: false)
        totalBytes = 0
    }

    func report() -> WaveformMetalResourceCacheReport {
        WaveformMetalResourceCacheReport(
            entryCount: entries.count,
            totalBytes: totalBytes,
            memoryBudgetBytes: memoryBudgetBytes,
            cacheHitCount: cacheHitCount,
            cacheMissCount: cacheMissCount,
            evictionCount: evictionCount,
            bufferUploadCount: bufferUploadCount
        )
    }

    private func evictIfNeeded() {
        guard totalBytes > memoryBudgetBytes else {
            return
        }

        let keysByLeastRecentUse = entries.sorted {
            $0.value.lastAccessTick < $1.value.lastAccessTick
        }
        .map(\.key)

        for key in keysByLeastRecentUse where totalBytes > memoryBudgetBytes {
            removeEntry(for: key)
            evictionCount += 1
        }
    }

    private func removeEntry(for key: String) {
        guard let entry = entries.removeValue(forKey: key) else {
            return
        }

        totalBytes -= max(0, entry.payload.descriptor.estimatedBytes)
        totalBytes = max(0, totalBytes)
    }

    @discardableResult
    private func markAccess(for key: String) -> Entry? {
        guard var entry = entries[key] else {
            return nil
        }

        accessTick &+= 1
        entry.lastAccessTick = accessTick
        entries[key] = entry
        return entry
    }
}
