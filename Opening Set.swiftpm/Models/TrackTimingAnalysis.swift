import Foundation

struct BeatGridMarker: Identifiable, Codable, Equatable, Hashable, Sendable {
    var index: Int
    var time: TimeInterval
    var isDownbeat: Bool
    var isPhraseBoundary: Bool

    var id: Int {
        index
    }

    init(
        index: Int,
        time: TimeInterval,
        isDownbeat: Bool,
        isPhraseBoundary: Bool
    ) {
        self.index = index
        self.time = time
        self.isDownbeat = isDownbeat
        self.isPhraseBoundary = isPhraseBoundary
    }
}

enum TrackTimingAnalysisMethod: String, Codable, CaseIterable, Equatable, Hashable, Sendable {
    case audioDetected
    case metadataFallback
}

struct TrackTimingAnalysis: Equatable, Hashable, Sendable, Codable {
    private enum CodingKeys: String, CodingKey {
        case trackID
        case bpm
        case beatMarkers
        case firstBeatOffset
        case beatGridPhaseOffset
        case tempoConfidence
        case analysisMethod
    }

    var trackID: Track.ID
    var bpm: Double
    var beatMarkers: [BeatGridMarker]
    // Constant-grid anchor used for marker projection and downbeat indexing.
    // For analyzed grids this is expected to live near track start.
    var firstBeatOffset: TimeInterval
    // Beat-grid phase offset modulo beat period used for timeline projection.
    var beatGridPhaseOffset: TimeInterval
    var tempoConfidence: Double
    var analysisMethod: TrackTimingAnalysisMethod

    init(
        trackID: Track.ID,
        bpm: Double,
        beatMarkers: [BeatGridMarker],
        firstBeatOffset: TimeInterval = 0,
        beatGridPhaseOffset: TimeInterval? = nil,
        tempoConfidence: Double = 0,
        analysisMethod: TrackTimingAnalysisMethod = .metadataFallback
    ) {
        let sortedMarkers = beatMarkers.sorted { $0.index < $1.index }
        let sanitizedBPM = max(0, bpm)
        let secondsPerBeat = sanitizedBPM > 0 ? (60 / sanitizedBPM) : nil

        let explicitPrincipalOffset = max(0, firstBeatOffset)
        let hasExplicitPrincipalOffset = firstBeatOffset.isFinite && firstBeatOffset > 0
        let resolvedPrincipalOffset: TimeInterval
        if hasExplicitPrincipalOffset {
            resolvedPrincipalOffset = explicitPrincipalOffset
        } else {
            resolvedPrincipalOffset = max(0, sortedMarkers.first.map(\.time) ?? explicitPrincipalOffset)
        }

        let resolvedPhaseOffset: TimeInterval = {
            if let beatGridPhaseOffset {
                return Self.normalizedPhaseOffset(beatGridPhaseOffset, secondsPerBeat: secondsPerBeat)
            }

            if let firstMarkerTime = sortedMarkers.first?.time {
                return Self.normalizedPhaseOffset(firstMarkerTime, secondsPerBeat: secondsPerBeat)
            }

            return Self.normalizedPhaseOffset(resolvedPrincipalOffset, secondsPerBeat: secondsPerBeat)
        }()
        let alignedPrincipalOffset = Self.alignedPrincipalOffset(
            resolvedPrincipalOffset,
            phaseOffset: resolvedPhaseOffset,
            secondsPerBeat: secondsPerBeat
        )

        self.trackID = trackID
        self.bpm = sanitizedBPM
        self.beatMarkers = sortedMarkers
        self.firstBeatOffset = alignedPrincipalOffset
        self.beatGridPhaseOffset = resolvedPhaseOffset
        self.tempoConfidence = min(1, max(0, tempoConfidence))
        self.analysisMethod = analysisMethod
    }

    var secondsPerBeat: TimeInterval? {
        guard bpm > 0 else {
            return nil
        }

        return 60 / bpm
    }

    func projectedBeatMarkers(
        in startTime: TimeInterval,
        duration: TimeInterval,
        includeNeighboringBeats: Bool = true,
        maxMarkerCount: Int = 4_096
    ) -> [BeatGridMarker] {
        guard let secondsPerBeat, secondsPerBeat > 0 else {
            return []
        }

        let clampedStart = max(0, startTime)
        let clampedDuration = max(0, duration)
        let endTime = clampedStart + clampedDuration
        let maxMarkerCount = max(1, maxMarkerCount)

        if clampedDuration == 0 {
            if includeNeighboringBeats {
                return nearestProjectedBeat(to: clampedStart, secondsPerBeat: secondsPerBeat).map { [$0] } ?? []
            }
            return []
        }

        let phaseOffset = Self.normalizedPhaseOffset(beatGridPhaseOffset, secondsPerBeat: secondsPerBeat)
        let principalBeatNumber = principalBeatNumber(
            phaseOffset: phaseOffset,
            secondsPerBeat: secondsPerBeat
        )
        let tolerance = min(0.001, secondsPerBeat * 0.01)

        let firstBeatInRange = Int(ceil((clampedStart - phaseOffset) / secondsPerBeat))
        let lastBeatInRange = Int(floor((endTime - phaseOffset) / secondsPerBeat))

        var startBeatNumber = firstBeatInRange
        var endBeatNumber = lastBeatInRange
        if includeNeighboringBeats {
            startBeatNumber -= 1
            endBeatNumber += 1
        }

        if endBeatNumber < startBeatNumber {
            if includeNeighboringBeats {
                return nearestProjectedBeat(to: clampedStart, secondsPerBeat: secondsPerBeat).map { [$0] } ?? []
            }
            return []
        }

        if endBeatNumber - startBeatNumber + 1 > maxMarkerCount {
            endBeatNumber = startBeatNumber + maxMarkerCount - 1
        }

        var markers: [BeatGridMarker] = []
        markers.reserveCapacity(maxMarkerCount)

        for beatNumber in startBeatNumber...endBeatNumber {
            let rawTime = phaseOffset + (Double(beatNumber) * secondsPerBeat)
            if !includeNeighboringBeats {
                if rawTime < clampedStart - tolerance || rawTime > endTime + tolerance {
                    continue
                }
            }

            markers.append(
                makeMarker(
                    beatNumber: beatNumber,
                    phaseOffset: phaseOffset,
                    secondsPerBeat: secondsPerBeat,
                    principalBeatNumber: principalBeatNumber
                )
            )
        }

        return Array(markers.prefix(maxMarkerCount))
    }

    func beatMarkers(
        in startTime: TimeInterval,
        duration: TimeInterval,
        includeNeighboringBeats: Bool = true
    ) -> [BeatGridMarker] {
        let projected = projectedBeatMarkers(
            in: startTime,
            duration: duration,
            includeNeighboringBeats: includeNeighboringBeats
        )
        if !projected.isEmpty {
            return projected
        }

        guard !beatMarkers.isEmpty else {
            return []
        }

        let clampedStart = max(0, startTime)
        let clampedDuration = max(0, duration)
        let endTime = clampedStart + clampedDuration

        if clampedDuration == 0 {
            return includeNeighboringBeats ? nearestBeat(to: clampedStart).map { [$0] } ?? [] : []
        }

        var markersInRange = beatMarkers.filter { marker in
            marker.time >= clampedStart && marker.time <= endTime
        }

        guard includeNeighboringBeats else {
            return markersInRange
        }

        if let leadingNeighbor = beatMarkers.last(where: { $0.time < clampedStart }),
           leadingNeighbor.id != markersInRange.first?.id {
            markersInRange.insert(leadingNeighbor, at: 0)
        }

        if let trailingNeighbor = beatMarkers.first(where: { $0.time > endTime }),
           trailingNeighbor.id != markersInRange.last?.id {
            markersInRange.append(trailingNeighbor)
        }

        return markersInRange
    }

    func nearestBeat(to time: TimeInterval) -> BeatGridMarker? {
        if let projected = nearestProjectedBeat(to: max(0, time), secondsPerBeat: secondsPerBeat),
           projected.time.isFinite {
            return projected
        }

        guard !beatMarkers.isEmpty else {
            return nil
        }

        let targetTime = max(0, time)
        return beatMarkers.min { lhs, rhs in
            abs(lhs.time - targetTime) < abs(rhs.time - targetTime)
        }
    }

    private func nearestProjectedBeat(
        to time: TimeInterval,
        secondsPerBeat: TimeInterval?
    ) -> BeatGridMarker? {
        guard let secondsPerBeat, secondsPerBeat > 0 else {
            return nil
        }

        let phaseOffset = Self.normalizedPhaseOffset(beatGridPhaseOffset, secondsPerBeat: secondsPerBeat)
        let principalBeatNumber = principalBeatNumber(
            phaseOffset: phaseOffset,
            secondsPerBeat: secondsPerBeat
        )

        let exactBeat = (time - phaseOffset) / secondsPerBeat
        let nearestBeatNumber = Int(exactBeat.rounded())

        return makeMarker(
            beatNumber: nearestBeatNumber,
            phaseOffset: phaseOffset,
            secondsPerBeat: secondsPerBeat,
            principalBeatNumber: principalBeatNumber
        )
    }

    private func principalBeatNumber(
        phaseOffset: TimeInterval,
        secondsPerBeat: TimeInterval
    ) -> Int {
        guard secondsPerBeat > 0 else {
            return 0
        }

        let beatNumber = (max(0, firstBeatOffset) - phaseOffset) / secondsPerBeat
        return Int(beatNumber.rounded(.toNearestOrAwayFromZero))
    }

    private func makeMarker(
        beatNumber: Int,
        phaseOffset: TimeInterval,
        secondsPerBeat: TimeInterval,
        principalBeatNumber: Int
    ) -> BeatGridMarker {
        let time = phaseOffset + (Double(beatNumber) * secondsPerBeat)
        let relativeToPrincipal = beatNumber - principalBeatNumber

        return BeatGridMarker(
            index: beatNumber,
            time: time,
            isDownbeat: relativeToPrincipal.isMultiple(of: 4),
            isPhraseBoundary: relativeToPrincipal.isMultiple(of: 16)
        )
    }

    static func normalizedPhaseOffset(
        _ value: TimeInterval,
        secondsPerBeat: TimeInterval?
    ) -> TimeInterval {
        guard value.isFinite else {
            return 0
        }

        guard let secondsPerBeat,
              secondsPerBeat.isFinite,
              secondsPerBeat > 0 else {
            return max(0, value)
        }

        var normalized = value.truncatingRemainder(dividingBy: secondsPerBeat)
        if normalized < 0 {
            normalized += secondsPerBeat
        }

        if abs(normalized - secondsPerBeat) <= 0.000_001 {
            normalized = 0
        }

        return normalized
    }

    static func alignedPrincipalOffset(
        _ value: TimeInterval,
        phaseOffset: TimeInterval,
        secondsPerBeat: TimeInterval?
    ) -> TimeInterval {
        let clamped = max(0, value)
        guard let secondsPerBeat,
              secondsPerBeat.isFinite,
              secondsPerBeat > 0 else {
            return clamped
        }

        let normalizedPhase = normalizedPhaseOffset(phaseOffset, secondsPerBeat: secondsPerBeat)
        let beatNumber = ((clamped - normalizedPhase) / secondsPerBeat).rounded(.toNearestOrAwayFromZero)
        let projected = normalizedPhase + (beatNumber * secondsPerBeat)
        return max(0, projected)
    }
}

extension TrackTimingAnalysis {
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

        let trackID = try container.decode(Track.ID.self, forKey: .trackID)
        let bpm = try container.decode(Double.self, forKey: .bpm)
        let beatMarkers = try container.decode([BeatGridMarker].self, forKey: .beatMarkers)
        let firstBeatOffset = try container.decodeIfPresent(TimeInterval.self, forKey: .firstBeatOffset) ?? 0
        let beatGridPhaseOffset = try container.decodeIfPresent(TimeInterval.self, forKey: .beatGridPhaseOffset)
        let tempoConfidence = try container.decodeIfPresent(Double.self, forKey: .tempoConfidence) ?? 0
        let analysisMethod = try container.decodeIfPresent(TrackTimingAnalysisMethod.self, forKey: .analysisMethod)
            ?? .metadataFallback

        self.init(
            trackID: trackID,
            bpm: bpm,
            beatMarkers: beatMarkers,
            firstBeatOffset: firstBeatOffset,
            beatGridPhaseOffset: beatGridPhaseOffset,
            tempoConfidence: tempoConfidence,
            analysisMethod: analysisMethod
        )
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(trackID, forKey: .trackID)
        try container.encode(bpm, forKey: .bpm)
        try container.encode(beatMarkers, forKey: .beatMarkers)
        try container.encode(firstBeatOffset, forKey: .firstBeatOffset)
        try container.encode(beatGridPhaseOffset, forKey: .beatGridPhaseOffset)
        try container.encode(tempoConfidence, forKey: .tempoConfidence)
        try container.encode(analysisMethod, forKey: .analysisMethod)
    }
}

enum TrackTimingAnalysisSource: String, Codable, CaseIterable, Equatable, Hashable, Sendable {
    case computed
    case cache
}

struct TrackTimingAnalysisOutcome: Equatable, Sendable {
    var analysis: TrackTimingAnalysis
    var source: TrackTimingAnalysisSource
    var diagnostics: TrackTimingAnalysisDiagnostics?

    init(
        analysis: TrackTimingAnalysis,
        source: TrackTimingAnalysisSource,
        diagnostics: TrackTimingAnalysisDiagnostics? = nil
    ) {
        self.analysis = analysis
        self.source = source
        self.diagnostics = diagnostics
    }
}
