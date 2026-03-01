import Foundation

struct TrackTimingBeatTrackingResult: Equatable, Sendable {
    var estimatedBPM: Double?
    var coarseBeatFrames: [Int]
    var supportBeatFrames: [Int] = []
    var confidence: Double
}

protocol TrackTimingBeatTracking: Sendable {
    func trackBeats(
        detectionFunction: [Double],
        stepSizeFrames: Int,
        sampleRate: Double,
        trackFrameCount: Int
    ) -> TrackTimingBeatTrackingResult
}

struct DefaultTrackTimingBeatTracker: TrackTimingBeatTracking {
    private static let epsilon = 0.0000008

    private let minimumBPM: Double
    private let maximumBPM: Double
    private let inputTempoBPM: Double
    private let alpha: Double
    private let tightness: Double

    init(
        minimumBPM: Double = 70,
        maximumBPM: Double = 180,
        inputTempoBPM: Double = 120,
        alpha: Double = 0.9,
        tightness: Double = 4
    ) {
        self.minimumBPM = max(40, minimumBPM)
        self.maximumBPM = max(self.minimumBPM + 20, maximumBPM)
        self.inputTempoBPM = max(40, inputTempoBPM)
        self.alpha = min(0.99, max(0.5, alpha))
        self.tightness = max(1, tightness)
    }

    func trackBeats(
        detectionFunction: [Double],
        stepSizeFrames: Int,
        sampleRate: Double,
        trackFrameCount: Int
    ) -> TrackTimingBeatTrackingResult {
        guard sampleRate.isFinite,
              sampleRate > 0,
              stepSizeFrames > 0,
              trackFrameCount > 0,
              detectionFunction.count >= 4 else {
            return TrackTimingBeatTrackingResult(
                estimatedBPM: nil,
                coarseBeatFrames: [],
                supportBeatFrames: [],
                confidence: 0
            )
        }

        let df = detectionFunction.map { value in
            value.isFinite ? max(0, value) : 0
        }
        guard df.contains(where: { $0 > 0 }) else {
            return TrackTimingBeatTrackingResult(
                estimatedBPM: nil,
                coarseBeatFrames: [],
                supportBeatFrames: [],
                confidence: 0
            )
        }

        let beatPeriodPath = calculateBeatPeriod(
            detectionFunction: df,
            inputTempoBPM: inputTempoBPM,
            constrainTempo: false
        )
        guard !beatPeriodPath.isEmpty else {
            return TrackTimingBeatTrackingResult(
                estimatedBPM: nil,
                coarseBeatFrames: [],
                supportBeatFrames: [],
                confidence: 0
            )
        }

        let beatIndices = calculateBeats(
            detectionFunction: df,
            beatPeriodPath: beatPeriodPath,
            alpha: alpha,
            tightness: tightness
        )

        let coarseBeatFrames = deduplicatedSortedFrames(
            beatIndices.map { index in
                Int((Double(index * stepSizeFrames) + Double(stepSizeFrames / 2)).rounded())
            },
            trackFrameCount: trackFrameCount
        )
        guard coarseBeatFrames.count >= 2 else {
            return TrackTimingBeatTrackingResult(
                estimatedBPM: nil,
                coarseBeatFrames: coarseBeatFrames,
                supportBeatFrames: coarseBeatFrames,
                confidence: 0
            )
        }

        guard let beatLengthFrames = estimateBeatLengthFrames(
            beatFrames: coarseBeatFrames,
            beatPeriodPath: beatPeriodPath,
            stepSizeFrames: stepSizeFrames
        ) else {
            return TrackTimingBeatTrackingResult(
                estimatedBPM: nil,
                coarseBeatFrames: coarseBeatFrames,
                supportBeatFrames: coarseBeatFrames,
                confidence: 0
            )
        }

        let estimatedBPM = normalizedBPM((60 * sampleRate) / beatLengthFrames)
        guard let estimatedBPM,
              estimatedBPM.isFinite,
              estimatedBPM > 0 else {
            return TrackTimingBeatTrackingResult(
                estimatedBPM: nil,
                coarseBeatFrames: coarseBeatFrames,
                supportBeatFrames: coarseBeatFrames,
                confidence: 0
            )
        }

        let supportBeatFrames = synthesizeSupportBeatFrames(
            firstDetectedBeatFrame: coarseBeatFrames.first ?? 0,
            beatLengthFrames: beatLengthFrames,
            trackFrameCount: trackFrameCount
        )

        let confidence = confidenceScore(
            detectionFunction: df,
            beatIndices: beatIndices,
            coarseBeatFrames: coarseBeatFrames,
            supportBeatFrames: supportBeatFrames,
            beatLengthFrames: beatLengthFrames
        )

        return TrackTimingBeatTrackingResult(
            estimatedBPM: estimatedBPM,
            coarseBeatFrames: coarseBeatFrames,
            supportBeatFrames: supportBeatFrames,
            confidence: confidence
        )
    }

    private func calculateBeatPeriod(
        detectionFunction: [Double],
        inputTempoBPM: Double,
        constrainTempo: Bool
    ) -> [Int] {
        let weightingLength = 128
        let rayleighParam = ((60 * 44_100) / 512.0) / inputTempoBPM

        let weighting: [Double] = (0..<weightingLength).map { index in
            let value = Double(index)
            if constrainTempo {
                let variance = pow(rayleighParam / 4, 2)
                guard variance > 0 else { return 0 }
                return exp(-(pow(value - rayleighParam, 2)) / (2 * variance))
            }

            let denom = pow(rayleighParam, 2)
            guard denom > 0 else { return 0 }
            return (value / denom) * exp(-(pow(value, 2)) / (2 * denom))
        }

        let windowLength = 512
        let hopSize = 128
        let frameCount = detectionFunction.count

        var rcfMatrix: [[Double]] = []
        rcfMatrix.reserveCapacity(max(1, frameCount / hopSize + 1))

        var start = -(windowLength / 2)
        while start < frameCount - (windowLength / 2) {
            var frame = [Double](repeating: 0, count: windowLength)
            for offset in 0..<windowLength {
                let sourceIndex = start + offset
                if sourceIndex >= 0, sourceIndex < frameCount {
                    frame[offset] = detectionFunction[sourceIndex]
                }
            }

            let rcf = resonatorCombFilterResponse(
                detectionFrame: frame,
                weighting: weighting
            )
            rcfMatrix.append(rcf)
            start += hopSize
        }

        return viterbiDecode(
            rcfMatrix: rcfMatrix,
            weighting: weighting
        )
    }

    private func resonatorCombFilterResponse(
        detectionFrame: [Double],
        weighting: [Double]
    ) -> [Double] {
        var thresholded = adaptiveThreshold(detectionFrame)
        let frameLength = thresholded.count
        let responseLength = weighting.count

        var autocorrelation = [Double](repeating: 0, count: frameLength)
        for lag in 0..<frameLength {
            let overlapLength = frameLength - lag
            guard overlapLength > 0 else { continue }

            var sum = 0.0
            for sampleIndex in 0..<overlapLength {
                sum += thresholded[sampleIndex] * thresholded[sampleIndex + lag]
            }
            autocorrelation[lag] = sum / Double(overlapLength)
        }

        let combElements = 4
        var response = [Double](repeating: 0, count: responseLength)
        for period in 2..<responseLength {
            var periodResponse = 0.0
            for element in 1...combElements {
                let normalization = Double((2 * element) - 1)
                for offset in (1 - element)...(element - 1) {
                    let acfIndex = (element * period) + offset - 1
                    if acfIndex >= 0, acfIndex < autocorrelation.count {
                        periodResponse += (autocorrelation[acfIndex] * weighting[period - 1]) / normalization
                    }
                }
            }
            response[period - 1] = periodResponse
        }

        thresholded = adaptiveThreshold(response)
        var normalized = thresholded.map { max(0, $0) + Self.epsilon }
        let sum = normalized.reduce(0, +)
        if sum > 0 {
            normalized = normalized.map { $0 / sum }
        }
        return normalized
    }

    private func viterbiDecode(
        rcfMatrix: [[Double]],
        weighting: [Double]
    ) -> [Int] {
        guard rcfMatrix.count >= 2,
              let stateCount = rcfMatrix.first?.count,
              stateCount > 0 else {
            return []
        }

        let timeCount = rcfMatrix.count
        let sigma = 8.0

        var transition = Array(
            repeating: Array(repeating: 0.0, count: stateCount),
            count: stateCount
        )
        if stateCount > 40 {
            for destination in 20..<(stateCount - 20) {
                for source in 20..<(stateCount - 20) {
                    let mean = Double(destination)
                    transition[destination][source] = exp(
                        -pow(Double(source) - mean, 2) / (2 * pow(sigma, 2))
                    )
                }
            }
        }

        var delta = Array(
            repeating: Array(repeating: 0.0, count: stateCount),
            count: timeCount
        )
        var psi = Array(
            repeating: Array(repeating: 0, count: stateCount),
            count: timeCount
        )

        for state in 0..<stateCount {
            let prior = state < weighting.count ? weighting[state] : 0
            delta[0][state] = prior * rcfMatrix[0][state]
        }
        normalizeUnitSum(&delta[0])

        for time in 1..<timeCount {
            for destination in 0..<stateCount {
                var bestScore = 0.0
                var bestSource = 0

                for source in 0..<stateCount {
                    let score = delta[time - 1][source] * transition[destination][source]
                    if score > bestScore {
                        bestScore = score
                        bestSource = source
                    }
                }

                delta[time][destination] = bestScore * rcfMatrix[time][destination]
                psi[time][destination] = bestSource
            }

            normalizeUnitSum(&delta[time])
        }

        var path = Array(repeating: 0, count: timeCount)
        path[timeCount - 1] = indexOfMaximum(delta[timeCount - 1])

        if timeCount > 1 {
            for time in stride(from: timeCount - 2, through: 1, by: -1) {
                path[time] = psi[time + 1][path[time + 1]]
            }
            path[0] = psi[1][path[1]]
        }

        return path
    }

    private func calculateBeats(
        detectionFunction: [Double],
        beatPeriodPath: [Int],
        alpha: Double,
        tightness: Double
    ) -> [Int] {
        guard !detectionFunction.isEmpty, !beatPeriodPath.isEmpty else {
            return []
        }

        let frameCount = detectionFunction.count
        var cumulativeScore = [Double](repeating: 0, count: frameCount)
        var backlink = [Int](repeating: -1, count: frameCount)
        let localScore = detectionFunction

        var previousPeriod = 0
        var transitionWeights: [Double] = []
        var transitionMin = 0

        for frame in 0..<frameCount {
            let periodIndex = min(beatPeriodPath.count - 1, frame / 128)
            let period = max(2, beatPeriodPath[periodIndex])
            let periodRangeMin = period * -2
            let periodRangeMax = period / -2

            if period != previousPeriod {
                previousPeriod = period
                transitionMin = periodRangeMin
                let length = periodRangeMax - periodRangeMin + 1
                transitionWeights = [Double](repeating: 0, count: max(1, length))

                for index in 0..<transitionWeights.count {
                    let mean = Double(period)
                    let numerator = (round(2 * mean) - Double(index)) / mean
                    let validNumerator = max(numerator, 0.000_001)
                    transitionWeights[index] = exp(
                        -0.5 * pow(tightness * log(validNumerator), 2)
                    )
                }
            }

            var bestPreviousScore = 0.0
            var bestPreviousIndex = 0

            for transitionIndex in 0..<transitionWeights.count {
                let candidateIndex = frame + transitionMin + transitionIndex
                if candidateIndex < 0 {
                    continue
                }

                let candidateScore = transitionWeights[transitionIndex] * cumulativeScore[candidateIndex]
                if candidateScore > bestPreviousScore {
                    bestPreviousScore = candidateScore
                    bestPreviousIndex = candidateIndex
                }
            }

            cumulativeScore[frame] = (alpha * bestPreviousScore) + ((1 - alpha) * localScore[frame])
            backlink[frame] = bestPreviousIndex
        }

        let trailingPeriod = max(2, beatPeriodPath.last ?? 2)
        let tailStart = max(0, frameCount - trailingPeriod)
        let startpoint = tailStart + indexOfMaximum(Array(cumulativeScore[tailStart..<frameCount]))

        var reversedBeats: [Int] = [startpoint]
        while let last = reversedBeats.last,
              last >= 0,
              last < backlink.count,
              backlink[last] > 0 {
            let previous = backlink[last]
            if previous == last {
                break
            }
            reversedBeats.append(previous)
        }

        return reversedBeats.reversed()
    }

    private func estimateBeatLengthFrames(
        beatFrames: [Int],
        beatPeriodPath: [Int],
        stepSizeFrames: Int
    ) -> Double? {
        let frameIntervals = zip(beatFrames, beatFrames.dropFirst()).map { pair in
            Double(pair.1 - pair.0)
        }.filter { $0 > 0 }

        if !frameIntervals.isEmpty {
            let sorted = frameIntervals.sorted()
            return sorted[sorted.count / 2]
        }

        let positivePeriods = beatPeriodPath.filter { $0 > 0 }.map(Double.init)
        guard !positivePeriods.isEmpty else {
            return nil
        }

        let sortedPeriods = positivePeriods.sorted()
        return sortedPeriods[sortedPeriods.count / 2] * Double(stepSizeFrames)
    }

    private func synthesizeSupportBeatFrames(
        firstDetectedBeatFrame: Int,
        beatLengthFrames: Double,
        trackFrameCount: Int
    ) -> [Int] {
        guard beatLengthFrames.isFinite,
              beatLengthFrames > 1,
              trackFrameCount > 0 else {
            return [max(0, firstDetectedBeatFrame)]
        }

        let phase = positiveModulo(Double(firstDetectedBeatFrame), beatLengthFrames)
        let minGap = max(1, Int((beatLengthFrames * 0.4).rounded()))

        var supportFrames: [Int] = []
        supportFrames.reserveCapacity(max(8, Int(Double(trackFrameCount) / beatLengthFrames) + 2))

        var frame = phase
        while frame <= Double(trackFrameCount) {
            let quantized = max(0, Int(frame.rounded()))
            append(frame: quantized, to: &supportFrames, minimumGap: minGap)
            frame += beatLengthFrames
        }

        if supportFrames.isEmpty {
            supportFrames.append(max(0, Int(phase.rounded())))
        }

        return supportFrames
    }

    private func confidenceScore(
        detectionFunction: [Double],
        beatIndices: [Int],
        coarseBeatFrames: [Int],
        supportBeatFrames: [Int],
        beatLengthFrames: Double
    ) -> Double {
        guard !detectionFunction.isEmpty,
              !coarseBeatFrames.isEmpty,
              beatLengthFrames.isFinite,
              beatLengthFrames > 0 else {
            return 0
        }

        let strongestDetection = max(Self.epsilon, detectionFunction.max() ?? Self.epsilon)
        let sampledScores: [Double] = beatIndices.compactMap { index in
            guard index >= 0, index < detectionFunction.count else {
                return nil
            }
            return detectionFunction[index]
        }
        let averageBeatStrength = sampledScores.isEmpty ? 0 : (sampledScores.reduce(0, +) / Double(sampledScores.count))
        let strengthScore = min(1, max(0, averageBeatStrength / strongestDetection))

        let intervals = zip(coarseBeatFrames, coarseBeatFrames.dropFirst()).map { pair in
            Double(pair.1 - pair.0)
        }.filter { $0 > 0 }
        let regularityScore: Double
        if intervals.count >= 2 {
            let mean = intervals.reduce(0, +) / Double(intervals.count)
            let variance = intervals.reduce(0) { partial, value in
                partial + pow(value - mean, 2)
            } / Double(intervals.count)
            let stdDev = sqrt(max(0, variance))
            let normalizedSpread = stdDev / max(1, mean)
            regularityScore = max(0, min(1, 1 - normalizedSpread))
        } else {
            regularityScore = 0
        }

        let coverageScore = min(
            1,
            Double(coarseBeatFrames.count) / Double(max(1, supportBeatFrames.count))
        )

        return min(
            1,
            max(
                0,
                (strengthScore * 0.45) +
                (regularityScore * 0.4) +
                (coverageScore * 0.15)
            )
        )
    }

    private func normalizedBPM(_ bpm: Double) -> Double? {
        guard bpm.isFinite, bpm > 0 else {
            return nil
        }

        var normalized = bpm
        while normalized < minimumBPM {
            normalized *= 2
        }
        while normalized > maximumBPM {
            normalized /= 2
        }

        guard normalized >= minimumBPM, normalized <= maximumBPM else {
            return nil
        }

        return normalized
    }

    private func adaptiveThreshold(_ values: [Double]) -> [Double] {
        guard !values.isEmpty else {
            return []
        }

        let preWindow = 8
        let postWindow = 7

        var smoothed = [Double](repeating: 0, count: values.count)
        for index in 0..<values.count {
            let first = max(0, index - preWindow)
            let last = min(values.count - 1, index + postWindow)
            let count = last - first + 1
            guard count > 0 else { continue }

            let sum = values[first...last].reduce(0, +)
            smoothed[index] = sum / Double(count)
        }

        return zip(values, smoothed).map { pair in
            max(0, pair.0 - pair.1)
        }
    }

    private func normalizeUnitSum(_ values: inout [Double]) {
        let sum = values.reduce(0, +)
        guard sum > 0 else {
            return
        }

        for index in values.indices {
            values[index] /= (sum + Self.epsilon)
        }
    }

    private func indexOfMaximum(_ values: [Double]) -> Int {
        guard let first = values.first else {
            return 0
        }

        var bestIndex = 0
        var bestValue = first
        for (index, value) in values.enumerated() where value > bestValue {
            bestValue = value
            bestIndex = index
        }
        return bestIndex
    }

    private func deduplicatedSortedFrames(
        _ frames: [Int],
        trackFrameCount: Int
    ) -> [Int] {
        let cleaned = frames.filter { frame in
            frame >= 0 && frame <= trackFrameCount
        }.sorted()

        var unique: [Int] = []
        unique.reserveCapacity(cleaned.count)
        for frame in cleaned {
            if unique.last != frame {
                unique.append(frame)
            }
        }
        return unique
    }

    private func append(
        frame: Int,
        to frames: inout [Int],
        minimumGap: Int
    ) {
        if let previous = frames.last {
            if frame - previous >= minimumGap {
                frames.append(frame)
            }
        } else {
            frames.append(frame)
        }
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
