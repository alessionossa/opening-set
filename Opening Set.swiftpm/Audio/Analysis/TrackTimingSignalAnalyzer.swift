import Foundation

struct TrackTimingSignalAnalysis: Equatable, Sendable {
    var estimatedBPM: Double?
    var coarseBeatFrames: [Int]
    var supportBeatFrames: [Int] = []
    var confidence: Double
}

protocol TrackTimingSignalAnalyzing: Sendable {
    func analyze(
        samples: [Float],
        sampleRate: Double
    ) -> TrackTimingSignalAnalysis
}

struct DefaultTrackTimingSignalAnalyzer: TrackTimingSignalAnalyzing {
    private static let defaultStepSeconds = TrackTimingConstants.defaultStepSeconds
    private static let maximumBinSizeHz = 50.0
    private static let minimumFFTFrameLength = 64
    private static let minimumDetectionValuesForTracking = 32

    private let stepSeconds: Double
    private let beatTracker: any TrackTimingBeatTracking

    init(
        stepSeconds: Double = defaultStepSeconds,
        beatTracker: any TrackTimingBeatTracking = DefaultTrackTimingBeatTracker()
    ) {
        self.stepSeconds = max(0.001, stepSeconds)
        self.beatTracker = beatTracker
    }

    func analyze(
        samples: [Float],
        sampleRate: Double
    ) -> TrackTimingSignalAnalysis {
        guard sampleRate.isFinite,
              sampleRate > 0,
              !samples.isEmpty else {
            return TrackTimingSignalAnalysis(
                estimatedBPM: nil,
                coarseBeatFrames: [],
                supportBeatFrames: [],
                confidence: 0
            )
        }

        let stepSizeFrames = max(
            1,
            Int((sampleRate * stepSeconds).rounded(.toNearestOrAwayFromZero))
        )
        let targetFrameLength = max(
            Self.minimumFFTFrameLength,
            Int((sampleRate / Self.maximumBinSizeHz).rounded(.up))
        )
        let frameLength = nextPowerOfTwo(max(targetFrameLength, stepSizeFrames * 2))

        guard samples.count >= frameLength + stepSizeFrames else {
            return TrackTimingSignalAnalysis(
                estimatedBPM: nil,
                coarseBeatFrames: [],
                supportBeatFrames: [],
                confidence: 0
            )
        }

        let detectionValues = complexSpectralDifference(
            samples: samples,
            frameLength: frameLength,
            stepSizeFrames: stepSizeFrames
        )
        let trackerValues = trimmedDetectionValues(detectionValues)

        guard trackerValues.count >= Self.minimumDetectionValuesForTracking else {
            return TrackTimingSignalAnalysis(
                estimatedBPM: nil,
                coarseBeatFrames: [],
                supportBeatFrames: [],
                confidence: 0
            )
        }

        let tracking = beatTracker.trackBeats(
            detectionFunction: trackerValues,
            stepSizeFrames: stepSizeFrames,
            sampleRate: sampleRate,
            trackFrameCount: samples.count
        )

        return TrackTimingSignalAnalysis(
            estimatedBPM: tracking.estimatedBPM,
            coarseBeatFrames: tracking.coarseBeatFrames,
            supportBeatFrames: tracking.supportBeatFrames,
            confidence: tracking.confidence
        )
    }

    private func complexSpectralDifference(
        samples: [Float],
        frameLength: Int,
        stepSizeFrames: Int
    ) -> [Double] {
        guard frameLength > 0,
              stepSizeFrames > 0,
              samples.count >= frameLength,
              let fftPlan = Radix2FFTPlan(length: frameLength) else {
            return []
        }

        let halfLength = (frameLength / 2) + 1
        let window = hanningWindow(length: frameLength)

        var frameReal = [Double](repeating: 0, count: frameLength)
        var frameImag = [Double](repeating: 0, count: frameLength)

        var magnitudeHistory = [Double](repeating: 0, count: halfLength)
        var phaseHistory = [Double](repeating: 0, count: halfLength)
        var phaseHistoryOld = [Double](repeating: 0, count: halfLength)

        var values: [Double] = []
        values.reserveCapacity(max(1, samples.count / stepSizeFrames))

        var frameStart = 0
        while frameStart + frameLength <= samples.count {
            for index in 0..<frameLength {
                frameReal[index] = Double(samples[frameStart + index]) * window[index]
                frameImag[index] = 0
            }

            fftPlan.transform(real: &frameReal, imag: &frameImag)

            var detection = 0.0
            for bin in 0..<halfLength {
                let real = frameReal[bin]
                let imag = frameImag[bin]
                let magnitude = hypot(real, imag)
                let phase = atan2(imag, real)

                let phaseDeviation = principalArgument(
                    phase - (2 * phaseHistory[bin]) + phaseHistoryOld[bin]
                )

                let measuredReal = magnitudeHistory[bin] - (magnitude * cos(phaseDeviation))
                let measuredImag = -(magnitude * sin(phaseDeviation))
                detection += hypot(measuredReal, measuredImag)

                phaseHistoryOld[bin] = phaseHistory[bin]
                phaseHistory[bin] = phase
                magnitudeHistory[bin] = magnitude
            }

            values.append(detection.isFinite ? detection : 0)
            frameStart += stepSizeFrames
        }

        return values
    }

    private func trimmedDetectionValues(_ values: [Double]) -> [Double] {
        guard !values.isEmpty else {
            return []
        }

        var nonZeroCount = values.count
        while nonZeroCount > 0 && values[nonZeroCount - 1] <= 0 {
            nonZeroCount -= 1
        }

        guard nonZeroCount > 2 else {
            return []
        }

        return Array(values[2..<nonZeroCount])
    }

    private func hanningWindow(length: Int) -> [Double] {
        guard length > 1 else {
            return [1]
        }

        let denominator = Double(length - 1)
        return (0..<length).map { index in
            0.5 - (0.5 * cos((2 * .pi * Double(index)) / denominator))
        }
    }

    private func principalArgument(_ value: Double) -> Double {
        let twoPi = 2 * Double.pi
        var normalized = (value + Double.pi).truncatingRemainder(dividingBy: -twoPi)
        normalized += Double.pi
        return normalized
    }

    private func nextPowerOfTwo(_ value: Int) -> Int {
        guard value > 1 else {
            return 1
        }

        var candidate = 1
        while candidate < value {
            candidate <<= 1
        }
        return candidate
    }
}

private struct Radix2FFTPlan: Sendable {
    let length: Int
    let bitReversedIndices: [Int]
    let stageTwiddles: [(cos: Double, sin: Double)]

    init?(length: Int) {
        guard length > 0,
              (length & (length - 1)) == 0 else {
            return nil
        }

        self.length = length
        let bits = Int(log2(Double(length)))
        self.bitReversedIndices = (0..<length).map { index in
            var value = index
            var reversed = 0
            for _ in 0..<bits {
                reversed = (reversed << 1) | (value & 1)
                value >>= 1
            }
            return reversed
        }

        var twiddles: [(cos: Double, sin: Double)] = []
        twiddles.reserveCapacity(bits)
        var segmentLength = 2
        while segmentLength <= length {
            let angle = -2 * Double.pi / Double(segmentLength)
            twiddles.append((cos: cos(angle), sin: sin(angle)))
            segmentLength <<= 1
        }
        self.stageTwiddles = twiddles
    }

    func transform(real: inout [Double], imag: inout [Double]) {
        guard real.count == length, imag.count == length else {
            return
        }

        for index in 0..<length {
            let target = bitReversedIndices[index]
            if target > index {
                real.swapAt(index, target)
                imag.swapAt(index, target)
            }
        }

        var segmentLength = 2
        var stageIndex = 0
        while segmentLength <= length {
            let halfLength = segmentLength / 2
            let twiddle = stageTwiddles[stageIndex]
            let wLenCos = twiddle.cos
            let wLenSin = twiddle.sin

            var start = 0
            while start < length {
                var wCos = 1.0
                var wSin = 0.0

                for offset in 0..<halfLength {
                    let left = start + offset
                    let right = left + halfLength

                    let vReal = (real[right] * wCos) - (imag[right] * wSin)
                    let vImag = (real[right] * wSin) + (imag[right] * wCos)

                    let uReal = real[left]
                    let uImag = imag[left]

                    real[left] = uReal + vReal
                    imag[left] = uImag + vImag
                    real[right] = uReal - vReal
                    imag[right] = uImag - vImag

                    let nextCos = (wCos * wLenCos) - (wSin * wLenSin)
                    let nextSin = (wCos * wLenSin) + (wSin * wLenCos)
                    wCos = nextCos
                    wSin = nextSin
                }

                start += segmentLength
            }

            segmentLength <<= 1
            stageIndex += 1
        }
    }
}
