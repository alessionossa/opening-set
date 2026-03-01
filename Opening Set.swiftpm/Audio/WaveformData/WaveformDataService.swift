import AVFoundation
import Foundation

enum WaveformDataError: Error, LocalizedError, Equatable, Sendable {
    case invalidTrackDuration(trackID: Track.ID, duration: TimeInterval)
    case bundledResourceMissing(fileName: String)
    case localFileUnavailable(path: String)
    case permissionDenied(path: String)
    case decodingFailed(trackID: Track.ID, message: String)
    case pyramidBuildFailed(trackID: Track.ID, message: String)
    case workerFailure(message: String)

    var errorDescription: String? {
        switch self {
        case .invalidTrackDuration(let trackID, let duration):
            return "Track \(trackID.rawValue) has invalid duration \(duration.formatted())."
        case .bundledResourceMissing(let fileName):
            return "Bundled waveform resource \(fileName) is unavailable."
        case .localFileUnavailable(let path):
            return "Waveform source file is unavailable at \(path)."
        case .permissionDenied(let path):
            return "Opening Set cannot read waveform source at \(path)."
        case .decodingFailed(let trackID, let message):
            return "Waveform decoding failed for \(trackID.rawValue): \(message)"
        case .pyramidBuildFailed(let trackID, let message):
            return "Waveform pyramid generation failed for \(trackID.rawValue): \(message)"
        case .workerFailure(let message):
            return message
        }
    }
}

struct WaveformDataFingerprint: Codable, Equatable, Hashable, Sendable {
    var sourceKind: TrackSourceKind
    var sourceReference: String
    var durationMillis: Int
}

struct WaveformDataCacheKey: Codable, Equatable, Hashable, Sendable {
    var pyramidVersion: Int
    var fingerprint: WaveformDataFingerprint
}

enum WaveformDataSource: String, Codable, CaseIterable, Equatable, Hashable, Sendable {
    case computed
    case cache
}

struct WaveformDataOutcome: Equatable, Sendable {
    var pyramid: WaveformDataPyramid
    var source: WaveformDataSource
}

struct WaveformProgressivePyramidSnapshot: Equatable, Sendable {
    var pyramid: WaveformDataPyramid
    var source: WaveformDataSource
    var completedSampleCount: Int
    var totalSampleCount: Int
    var isFinal: Bool

    var completionFraction: Double {
        guard totalSampleCount > 0 else {
            return isFinal ? 1 : 0
        }

        let clampedCompleted = min(max(0, completedSampleCount), totalSampleCount)
        return Double(clampedCompleted) / Double(totalSampleCount)
    }
}

enum WaveformPerformanceOperation: String, Codable, CaseIterable, Hashable, Sendable {
    case pyramidBuild
    case windowQuery
    case beatMarkerMapping
}

struct WaveformPerformanceStats: Equatable, Sendable {
    var sampleCount: Int
    var averageMillis: Double
    var p95Millis: Double
    var maxMillis: Double
    var estimatedCadenceHz: Double
}

struct WaveformPerformanceReport: Equatable, Sendable {
    var statsByOperation: [WaveformPerformanceOperation: WaveformPerformanceStats]
}

protocol WaveformDataAnalyzing: Sendable {
    func pyramid(for track: Track) async throws -> WaveformDataOutcome
    func progressivePyramid(
        for track: Track
    ) async -> AsyncThrowingStream<WaveformProgressivePyramidSnapshot, Error>
    func cachedPyramid(for track: Track) async -> WaveformDataPyramid?
    func window(
        for track: Track,
        timelineRange: WaveformTimelineRange,
        targetBucketCount: Int,
        levelIndex: Int?
    ) async throws -> WaveformWindowSlice
    func window(
        for track: Track,
        sampleRange: WaveformSampleRange,
        targetBucketCount: Int,
        levelIndex: Int?
    ) async throws -> WaveformWindowSlice
    func mapBeatMarkers(
        _ beatMarkers: [BeatGridMarker],
        for track: Track,
        levelIndex: Int?,
        targetBucketCount: Int?
    ) async throws -> [WaveformBeatMarkerIndex]
    func mapBeatMarkers(
        from analysis: TrackTimingAnalysis,
        for track: Track,
        timelineRange: WaveformTimelineRange?,
        includeNeighboringBeats: Bool,
        levelIndex: Int?,
        targetBucketCount: Int?
    ) async throws -> [WaveformBeatMarkerIndex]
    func performanceReport() async -> WaveformPerformanceReport
}

protocol WaveformTrackSourceResolving: Sendable {
    func resolveURL(for track: Track) throws -> URL
}

protocol WaveformAudioDecoding: Sendable {
    func decodeMonoSamples(from fileURL: URL, trackID: Track.ID) throws -> DecodedWaveformSamples
    func decodeMonoSamplesProgressively(
        from fileURL: URL,
        trackID: Track.ID,
        onChunk: @escaping (DecodedWaveformChunk) throws -> Void
    ) throws
}

struct DecodedWaveformChunk: Equatable, Sendable {
    var sampleRate: Double
    var totalSampleCount: Int
    var processedSampleCount: Int
    var samples: [Float]
    var isFinal: Bool
}

extension WaveformAudioDecoding {
    func decodeMonoSamplesProgressively(
        from fileURL: URL,
        trackID: Track.ID,
        onChunk: @escaping (DecodedWaveformChunk) throws -> Void
    ) throws {
        let decoded = try decodeMonoSamples(from: fileURL, trackID: trackID)
        try onChunk(
            DecodedWaveformChunk(
                sampleRate: decoded.sampleRate,
                totalSampleCount: decoded.samples.count,
                processedSampleCount: decoded.samples.count,
                samples: decoded.samples,
                isFinal: true
            )
        )
    }
}

protocol WaveformDataCaching: Sendable {
    func value(for key: WaveformDataCacheKey) async -> WaveformDataPyramid?
    func insert(_ pyramid: WaveformDataPyramid, for key: WaveformDataCacheKey) async
}

protocol WaveformDataFingerprinting: Sendable {
    func makeFingerprint(for track: Track) -> WaveformDataFingerprint
}

protocol WaveformPerformanceInstrumenting: Sendable {
    func record(
        operation: WaveformPerformanceOperation,
        elapsedNanoseconds: UInt64,
        outputCount: Int
    ) async
    func report() async -> WaveformPerformanceReport
}

actor InMemoryWaveformDataCache: WaveformDataCaching {
    private var storage: [WaveformDataCacheKey: WaveformDataPyramid] = [:]

    func value(for key: WaveformDataCacheKey) -> WaveformDataPyramid? {
        storage[key]
    }

    func insert(_ pyramid: WaveformDataPyramid, for key: WaveformDataCacheKey) {
        storage[key] = pyramid
    }
}

struct DefaultWaveformDataFingerprinter: WaveformDataFingerprinting {
    func makeFingerprint(for track: Track) -> WaveformDataFingerprint {
        WaveformDataFingerprint(
            sourceKind: track.source.kind,
            sourceReference: track.source.reference,
            durationMillis: Int((track.duration * 1_000).rounded(.toNearestOrAwayFromZero))
        )
    }
}

struct DefaultWaveformTrackSourceResolver: WaveformTrackSourceResolving {
    private let bundleProvider: @Sendable () -> Bundle
    private let fileExists: @Sendable (String) -> Bool
    private let fileReadable: @Sendable (String) -> Bool

    init(
        bundleProvider: @escaping @Sendable () -> Bundle = { .main },
        fileExists: @escaping @Sendable (String) -> Bool = { FileManager.default.fileExists(atPath: $0) },
        fileReadable: @escaping @Sendable (String) -> Bool = { FileManager.default.isReadableFile(atPath: $0) }
    ) {
        self.bundleProvider = bundleProvider
        self.fileExists = fileExists
        self.fileReadable = fileReadable
    }

    func resolveURL(for track: Track) throws -> URL {
        switch track.source.kind {
        case .bundledSample:
            let fileURL = URL(fileURLWithPath: track.source.reference)
            let resourceName = fileURL.deletingPathExtension().lastPathComponent
            let fileExtension = fileURL.pathExtension

            guard let resourceURL = bundleProvider().url(
                forResource: resourceName,
                withExtension: fileExtension.isEmpty ? nil : fileExtension
            ) else {
                throw WaveformDataError.bundledResourceMissing(fileName: track.source.reference)
            }

            return resourceURL
        case .localLibrary:
            let localURL = URL(fileURLWithPath: track.source.reference).standardizedFileURL
            let localPath = localURL.path

            guard fileExists(localPath) else {
                throw WaveformDataError.localFileUnavailable(path: localPath)
            }

            guard fileReadable(localPath) else {
                throw WaveformDataError.permissionDenied(path: localPath)
            }

            return localURL
        }
    }
}

struct AVFoundationWaveformAudioDecoder: WaveformAudioDecoding {
    private let framesPerBuffer: AVAudioFrameCount

    init(framesPerBuffer: AVAudioFrameCount = 4_096) {
        self.framesPerBuffer = max(512, framesPerBuffer)
    }

    func decodeMonoSamples(from fileURL: URL, trackID: Track.ID) throws -> DecodedWaveformSamples {
        var resolvedSampleRate: Double?
        var monoSamples: [Float] = []

        try decodeMonoSamplesProgressively(from: fileURL, trackID: trackID) { chunk in
            if resolvedSampleRate == nil {
                resolvedSampleRate = chunk.sampleRate
                monoSamples.reserveCapacity(max(chunk.totalSampleCount, chunk.samples.count))
            }

            if !chunk.samples.isEmpty {
                monoSamples.append(contentsOf: chunk.samples)
            }
        }

        guard let resolvedSampleRate, !monoSamples.isEmpty else {
            throw WaveformDataError.decodingFailed(
                trackID: trackID,
                message: "Decoded sample output is empty."
            )
        }

        return DecodedWaveformSamples(
            sampleRate: resolvedSampleRate,
            samples: monoSamples
        )
    }

    func decodeMonoSamplesProgressively(
        from fileURL: URL,
        trackID: Track.ID,
        onChunk: @escaping (DecodedWaveformChunk) throws -> Void
    ) throws {
        do {
            let audioFile = try AVAudioFile(
                forReading: fileURL,
                commonFormat: .pcmFormatFloat32,
                interleaved: false
            )
            let processingFormat = audioFile.processingFormat

            guard processingFormat.sampleRate.isFinite, processingFormat.sampleRate > 0 else {
                throw WaveformDataError.decodingFailed(
                    trackID: trackID,
                    message: "Invalid sample rate in decoded buffer."
                )
            }

            let channelCount = Int(processingFormat.channelCount)
            guard channelCount > 0 else {
                throw WaveformDataError.decodingFailed(
                    trackID: trackID,
                    message: "Decoded audio has no channels."
                )
            }

            let totalSampleCount = max(0, Int(audioFile.length))
            var processedSampleCount = 0
            var emittedAnyChunk = false
            var didEmitFinalChunk = false

            while audioFile.framePosition < audioFile.length {
                try Task.checkCancellation()

                let remainingFrames = AVAudioFrameCount(audioFile.length - audioFile.framePosition)
                let frameCount = min(framesPerBuffer, remainingFrames)

                guard let buffer = AVAudioPCMBuffer(
                    pcmFormat: processingFormat,
                    frameCapacity: frameCount
                ) else {
                    throw WaveformDataError.decodingFailed(
                        trackID: trackID,
                        message: "Failed to allocate decode buffer."
                    )
                }

                try audioFile.read(into: buffer, frameCount: frameCount)
                let decodedFrameCount = Int(buffer.frameLength)

                if decodedFrameCount == 0 {
                    break
                }

                guard let channelData = buffer.floatChannelData else {
                    throw WaveformDataError.decodingFailed(
                        trackID: trackID,
                        message: "Decoded buffer has no float channel data."
                    )
                }

                let inverseChannelCount = 1.0 / Float(channelCount)
                var monoChunk: [Float] = []
                monoChunk.reserveCapacity(decodedFrameCount)

                for frame in 0..<decodedFrameCount {
                    var mixedSample: Float = 0

                    for channel in 0..<channelCount {
                        mixedSample += channelData[channel][frame]
                    }

                    monoChunk.append(mixedSample * inverseChannelCount)
                }

                emittedAnyChunk = true
                processedSampleCount += monoChunk.count

                let isFinalChunk = audioFile.framePosition >= audioFile.length
                didEmitFinalChunk = didEmitFinalChunk || isFinalChunk

                try onChunk(
                    DecodedWaveformChunk(
                        sampleRate: processingFormat.sampleRate,
                        totalSampleCount: totalSampleCount,
                        processedSampleCount: processedSampleCount,
                        samples: monoChunk,
                        isFinal: isFinalChunk
                    )
                )
            }

            guard emittedAnyChunk else {
                throw WaveformDataError.decodingFailed(
                    trackID: trackID,
                    message: "Decoded sample output is empty."
                )
            }

            if !didEmitFinalChunk {
                try onChunk(
                    DecodedWaveformChunk(
                        sampleRate: processingFormat.sampleRate,
                        totalSampleCount: max(totalSampleCount, processedSampleCount),
                        processedSampleCount: processedSampleCount,
                        samples: [],
                        isFinal: true
                    )
                )
            }
        } catch let waveformError as WaveformDataError {
            throw waveformError
        } catch {
            throw WaveformDataError.decodingFailed(
                trackID: trackID,
                message: error.localizedDescription
            )
        }
    }
}

actor WaveformPerformanceInstrumentation: WaveformPerformanceInstrumenting {
    private struct Sample: Sendable {
        var elapsedNanoseconds: UInt64
        var outputCount: Int
    }

    private let maxSamplesPerOperation: Int
    private var samplesByOperation: [WaveformPerformanceOperation: [Sample]] = [:]

    init(maxSamplesPerOperation: Int = 240) {
        self.maxSamplesPerOperation = max(1, maxSamplesPerOperation)
    }

    func record(
        operation: WaveformPerformanceOperation,
        elapsedNanoseconds: UInt64,
        outputCount: Int
    ) {
        let elapsedNanoseconds = max(1, elapsedNanoseconds)
        var samples = samplesByOperation[operation, default: []]
        samples.append(
            Sample(
                elapsedNanoseconds: elapsedNanoseconds,
                outputCount: max(0, outputCount)
            )
        )

        if samples.count > maxSamplesPerOperation {
            samples.removeFirst(samples.count - maxSamplesPerOperation)
        }

        samplesByOperation[operation] = samples
    }

    func report() -> WaveformPerformanceReport {
        var statsByOperation: [WaveformPerformanceOperation: WaveformPerformanceStats] = [:]

        for operation in WaveformPerformanceOperation.allCases {
            let samples = samplesByOperation[operation, default: []]
            guard !samples.isEmpty else {
                continue
            }

            let elapsed = samples.map(\.elapsedNanoseconds).sorted()
            let sampleCount = elapsed.count
            let averageNanoseconds = Double(elapsed.reduce(UInt64(0), +)) / Double(sampleCount)
            let p95Index = min(sampleCount - 1, max(0, Int(ceil(Double(sampleCount) * 0.95)) - 1))
            let p95Nanoseconds = Double(elapsed[p95Index])
            let maxNanoseconds = Double(elapsed[sampleCount - 1])
            let averageMillis = averageNanoseconds / 1_000_000

            statsByOperation[operation] = WaveformPerformanceStats(
                sampleCount: sampleCount,
                averageMillis: averageMillis,
                p95Millis: p95Nanoseconds / 1_000_000,
                maxMillis: maxNanoseconds / 1_000_000,
                estimatedCadenceHz: averageNanoseconds > 0 ? 1_000_000_000 / averageNanoseconds : 0
            )
        }

        return WaveformPerformanceReport(statsByOperation: statsByOperation)
    }
}

actor DefaultWaveformDataService: WaveformDataAnalyzing {
    private let pyramidVersion: Int
    private let sourceResolver: any WaveformTrackSourceResolving
    private let decoder: any WaveformAudioDecoding
    private let pyramidBuilder: any WaveformPyramidBuilding
    private let cache: any WaveformDataCaching
    private let fingerprinter: any WaveformDataFingerprinting
    private let instrumentation: any WaveformPerformanceInstrumenting
    private let progressiveMinimumEmitInterval: TimeInterval
    private let progressiveMinimumBaseBucketDelta: Int

    private var inFlightByKey: [WaveformDataCacheKey: Task<WaveformDataPyramid, Error>] = [:]

    init(
        pyramidVersion: Int = 1,
        sourceResolver: any WaveformTrackSourceResolving = DefaultWaveformTrackSourceResolver(),
        decoder: any WaveformAudioDecoding = AVFoundationWaveformAudioDecoder(),
        pyramidBuilder: any WaveformPyramidBuilding = DefaultWaveformPyramidBuilder(),
        cache: any WaveformDataCaching = InMemoryWaveformDataCache(),
        fingerprinter: any WaveformDataFingerprinting = DefaultWaveformDataFingerprinter(),
        instrumentation: any WaveformPerformanceInstrumenting = WaveformPerformanceInstrumentation(),
        progressiveMinimumEmitInterval: TimeInterval = 0.11,
        progressiveMinimumBaseBucketDelta: Int = 48
    ) {
        self.pyramidVersion = max(1, pyramidVersion)
        self.sourceResolver = sourceResolver
        self.decoder = decoder
        self.pyramidBuilder = pyramidBuilder
        self.cache = cache
        self.fingerprinter = fingerprinter
        self.instrumentation = instrumentation
        self.progressiveMinimumEmitInterval = max(0.016, progressiveMinimumEmitInterval)
        self.progressiveMinimumBaseBucketDelta = max(8, progressiveMinimumBaseBucketDelta)
    }

    func pyramid(for track: Track) async throws -> WaveformDataOutcome {
        try validate(track)

        let key = cacheKey(for: track)

        if let cached = await cache.value(for: key) {
            return WaveformDataOutcome(pyramid: cached, source: .cache)
        }

        if let inFlightTask = inFlightByKey[key] {
            let reused = try await resolveInFlightTask(inFlightTask, trackID: track.id)
            return WaveformDataOutcome(pyramid: reused, source: .computed)
        }

        let task = Task(priority: .utility) {
            try await self.buildPyramid(for: track, emitProgress: nil)
        }

        inFlightByKey[key] = task

        do {
            let pyramid = try await task.value
            await cache.insert(pyramid, for: key)
            inFlightByKey[key] = nil
            return WaveformDataOutcome(pyramid: pyramid, source: .computed)
        } catch {
            inFlightByKey[key] = nil
            throw normalize(error, trackID: track.id)
        }
    }

    func progressivePyramid(
        for track: Track
    ) async -> AsyncThrowingStream<WaveformProgressivePyramidSnapshot, Error> {
        AsyncThrowingStream { continuation in
            let task = Task(priority: .utility) {
                do {
                    try await self.emitProgressivePyramid(
                        for: track,
                        continuation: continuation
                    )
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish()
                } catch {
                    let normalized = self.normalize(error, trackID: track.id)
                    continuation.finish(throwing: normalized)
                }
            }

            continuation.onTermination = { @Sendable _ in
                task.cancel()
            }
        }
    }

    func cachedPyramid(for track: Track) async -> WaveformDataPyramid? {
        let key = cacheKey(for: track)
        return await cache.value(for: key)
    }

    func window(
        for track: Track,
        timelineRange: WaveformTimelineRange,
        targetBucketCount: Int,
        levelIndex: Int? = nil
    ) async throws -> WaveformWindowSlice {
        let outcome = try await pyramid(for: track)

        let queryStartNanos = DispatchTime.now().uptimeNanoseconds
        let window = outcome.pyramid.window(
            timelineRange: timelineRange,
            targetBucketCount: targetBucketCount,
            levelIndex: levelIndex
        )
        let elapsed = DispatchTime.now().uptimeNanoseconds - queryStartNanos

        await instrumentation.record(
            operation: .windowQuery,
            elapsedNanoseconds: elapsed,
            outputCount: window.buckets.count
        )

        return window
    }

    func window(
        for track: Track,
        sampleRange: WaveformSampleRange,
        targetBucketCount: Int,
        levelIndex: Int? = nil
    ) async throws -> WaveformWindowSlice {
        let outcome = try await pyramid(for: track)

        let queryStartNanos = DispatchTime.now().uptimeNanoseconds
        let window = outcome.pyramid.window(
            sampleRange: sampleRange,
            targetBucketCount: targetBucketCount,
            levelIndex: levelIndex
        )
        let elapsed = DispatchTime.now().uptimeNanoseconds - queryStartNanos

        await instrumentation.record(
            operation: .windowQuery,
            elapsedNanoseconds: elapsed,
            outputCount: window.buckets.count
        )

        return window
    }

    func mapBeatMarkers(
        _ beatMarkers: [BeatGridMarker],
        for track: Track,
        levelIndex: Int? = nil,
        targetBucketCount: Int? = nil
    ) async throws -> [WaveformBeatMarkerIndex] {
        let outcome = try await pyramid(for: track)

        let mappingStartNanos = DispatchTime.now().uptimeNanoseconds
        let mapped = outcome.pyramid.mapBeatMarkers(
            beatMarkers,
            levelIndex: levelIndex,
            targetBucketCount: targetBucketCount
        )
        let elapsed = DispatchTime.now().uptimeNanoseconds - mappingStartNanos

        await instrumentation.record(
            operation: .beatMarkerMapping,
            elapsedNanoseconds: elapsed,
            outputCount: mapped.count
        )

        return mapped
    }

    func mapBeatMarkers(
        from analysis: TrackTimingAnalysis,
        for track: Track,
        timelineRange: WaveformTimelineRange? = nil,
        includeNeighboringBeats: Bool = true,
        levelIndex: Int? = nil,
        targetBucketCount: Int? = nil
    ) async throws -> [WaveformBeatMarkerIndex] {
        let outcome = try await pyramid(for: track)

        let mappingStartNanos = DispatchTime.now().uptimeNanoseconds
        let mapped = outcome.pyramid.mapBeatMarkers(
            from: analysis,
            timelineRange: timelineRange,
            includeNeighboringBeats: includeNeighboringBeats,
            levelIndex: levelIndex,
            targetBucketCount: targetBucketCount
        )
        let elapsed = DispatchTime.now().uptimeNanoseconds - mappingStartNanos

        await instrumentation.record(
            operation: .beatMarkerMapping,
            elapsedNanoseconds: elapsed,
            outputCount: mapped.count
        )

        return mapped
    }

    func performanceReport() async -> WaveformPerformanceReport {
        await instrumentation.report()
    }

    private func resolveInFlightTask(
        _ task: Task<WaveformDataPyramid, Error>,
        trackID: Track.ID
    ) async throws -> WaveformDataPyramid {
        do {
            return try await task.value
        } catch {
            throw normalize(error, trackID: trackID)
        }
    }

    private func emitProgressivePyramid(
        for track: Track,
        continuation: AsyncThrowingStream<WaveformProgressivePyramidSnapshot, Error>.Continuation
    ) async throws {
        try validate(track)

        let key = cacheKey(for: track)

        if let cached = await cache.value(for: key) {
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

        if let inFlightTask = inFlightByKey[key] {
            let reused = try await resolveInFlightTask(inFlightTask, trackID: track.id)
            continuation.yield(
                WaveformProgressivePyramidSnapshot(
                    pyramid: reused,
                    source: .computed,
                    completedSampleCount: reused.totalSampleCount,
                    totalSampleCount: reused.totalSampleCount,
                    isFinal: true
                )
            )
            return
        }

        let pyramid = try await buildPyramid(for: track) { snapshot in
            continuation.yield(snapshot)
        }
        await cache.insert(pyramid, for: key)
    }

    private func buildPyramid(
        for track: Track,
        emitProgress: (@Sendable (WaveformProgressivePyramidSnapshot) -> Void)?
    ) async throws -> WaveformDataPyramid {
        let sourceResolver = self.sourceResolver
        let decoder = self.decoder
        let pyramidBuilder = self.pyramidBuilder
        let instrumentation = self.instrumentation
        let progressiveMinimumEmitInterval = self.progressiveMinimumEmitInterval
        let progressiveMinimumBaseBucketDelta = self.progressiveMinimumBaseBucketDelta

        return try await Task.detached(priority: .utility) {
            let buildStartNanos = DispatchTime.now().uptimeNanoseconds
            let trackURL = try sourceResolver.resolveURL(for: track)

            let defaultBuilder = pyramidBuilder as? DefaultWaveformPyramidBuilder
            final class BuildState: @unchecked Sendable {
                var progressiveBuilder: WaveformProgressivePyramidBuilder?
                var fallbackSampleRate: Double?
                var fallbackSamples: [Float] = []
                var fallbackProcessedSampleCount: Int = 0
                var fallbackTotalSampleCount: Int = 0

                var lastEmissionNanos: UInt64 = 0
                var lastEmittedBaseBucketCount: Int = 0
                var lastEmittedCompletedSampleCount: Int = 0
            }
            let state = BuildState()

            try decoder.decodeMonoSamplesProgressively(
                from: trackURL,
                trackID: track.id
            ) { chunk in
                try Task.checkCancellation()

                let chunkTotalSampleCount = max(chunk.totalSampleCount, chunk.processedSampleCount)
                guard chunkTotalSampleCount > 0 else {
                    throw WaveformDataError.decodingFailed(
                        trackID: track.id,
                        message: "Decoded chunk reported no total sample count."
                    )
                }

                if let defaultBuilder {
                    if state.progressiveBuilder == nil {
                        state.progressiveBuilder = WaveformProgressivePyramidBuilder(
                            trackID: track.id,
                            sampleRate: chunk.sampleRate,
                            totalSampleCount: chunkTotalSampleCount,
                            baseSamplesPerBucket: defaultBuilder.progressiveBaseSamplesPerBucket,
                            downsampleFactor: defaultBuilder.progressiveDownsampleFactor,
                            maxLevelCount: defaultBuilder.progressiveMaxLevelCount
                        )
                    }

                    if !chunk.samples.isEmpty {
                        state.progressiveBuilder?.append(samples: chunk.samples)
                    }

                    guard let progressiveBuilder = state.progressiveBuilder, let emitProgress else {
                        return
                    }

                    let completedSampleCount = progressiveBuilder.completedSampleCount
                    let baseBucketCount = progressiveBuilder.baseCompletedBucketCount
                    guard baseBucketCount > 0 else {
                        return
                    }

                    let nowNanos = DispatchTime.now().uptimeNanoseconds
                    let shouldEmit: Bool
                    if state.lastEmissionNanos == 0 {
                        shouldEmit = true
                    } else {
                        let elapsedSeconds = Double(nowNanos - state.lastEmissionNanos) / 1_000_000_000
                        let bucketDelta = baseBucketCount - state.lastEmittedBaseBucketCount
                        let sampleDelta = completedSampleCount - state.lastEmittedCompletedSampleCount
                        let minimumSampleDelta = max(
                            1,
                            progressiveMinimumBaseBucketDelta * defaultBuilder.progressiveBaseSamplesPerBucket
                        )

                        shouldEmit = elapsedSeconds >= progressiveMinimumEmitInterval
                            && (bucketDelta >= progressiveMinimumBaseBucketDelta || sampleDelta >= minimumSampleDelta)
                    }

                    guard shouldEmit else {
                        return
                    }

                    emitProgress(
                        WaveformProgressivePyramidSnapshot(
                            pyramid: progressiveBuilder.snapshot(),
                            source: .computed,
                            completedSampleCount: completedSampleCount,
                            totalSampleCount: progressiveBuilder.totalSampleCount,
                            isFinal: false
                        )
                    )
                    state.lastEmissionNanos = nowNanos
                    state.lastEmittedBaseBucketCount = baseBucketCount
                    state.lastEmittedCompletedSampleCount = completedSampleCount
                    return
                }

                state.fallbackSampleRate = state.fallbackSampleRate ?? chunk.sampleRate
                state.fallbackTotalSampleCount = max(state.fallbackTotalSampleCount, chunkTotalSampleCount)
                state.fallbackProcessedSampleCount = max(
                    state.fallbackProcessedSampleCount,
                    chunk.processedSampleCount
                )

                if !chunk.samples.isEmpty {
                    state.fallbackSamples.append(contentsOf: chunk.samples)
                }
            }

            let finalPyramid: WaveformDataPyramid

            if var progressiveBuilder = state.progressiveBuilder {
                finalPyramid = progressiveBuilder.finish()
            } else {
                guard let fallbackSampleRate = state.fallbackSampleRate,
                      fallbackSampleRate.isFinite,
                      fallbackSampleRate > 0 else {
                    throw WaveformDataError.decodingFailed(
                        trackID: track.id,
                        message: "Decoded output reported no valid sample rate."
                    )
                }

                guard !state.fallbackSamples.isEmpty else {
                    throw WaveformDataError.decodingFailed(
                        trackID: track.id,
                        message: "Decoded sample output is empty."
                    )
                }

                let fallbackTotalSampleCount = max(
                    state.fallbackTotalSampleCount,
                    state.fallbackProcessedSampleCount,
                    state.fallbackSamples.count
                )
                let decoded = DecodedWaveformSamples(
                    sampleRate: fallbackSampleRate,
                    samples: Array(state.fallbackSamples.prefix(fallbackTotalSampleCount))
                )
                finalPyramid = try pyramidBuilder.build(trackID: track.id, decodedSamples: decoded)
            }

            if let emitProgress {
                emitProgress(
                    WaveformProgressivePyramidSnapshot(
                        pyramid: finalPyramid,
                        source: .computed,
                        completedSampleCount: finalPyramid.totalSampleCount,
                        totalSampleCount: finalPyramid.totalSampleCount,
                        isFinal: true
                    )
                )
            }

            let elapsed = DispatchTime.now().uptimeNanoseconds - buildStartNanos
            await instrumentation.record(
                operation: .pyramidBuild,
                elapsedNanoseconds: elapsed,
                outputCount: finalPyramid.levels.first?.bucketCount ?? 0
            )

            return finalPyramid
        }.value
    }

    private func validate(_ track: Track) throws {
        guard track.duration.isFinite, track.duration > 0 else {
            throw WaveformDataError.invalidTrackDuration(
                trackID: track.id,
                duration: track.duration
            )
        }
    }

    private func cacheKey(for track: Track) -> WaveformDataCacheKey {
        WaveformDataCacheKey(
            pyramidVersion: pyramidVersion,
            fingerprint: fingerprinter.makeFingerprint(for: track)
        )
    }

    private func normalize(_ error: Error, trackID: Track.ID) -> WaveformDataError {
        if let waveformError = error as? WaveformDataError {
            return waveformError
        }

        if let builderError = error as? WaveformPyramidBuilderError {
            return WaveformDataError.pyramidBuildFailed(
                trackID: trackID,
                message: builderError.localizedDescription
            )
        }

        if let localizedError = error as? LocalizedError,
           let message = localizedError.errorDescription,
           !message.isEmpty {
            return WaveformDataError.workerFailure(message: message)
        }

        return WaveformDataError.workerFailure(
            message: "Waveform processing failed for \(trackID.rawValue): \(error.localizedDescription)"
        )
    }
}
