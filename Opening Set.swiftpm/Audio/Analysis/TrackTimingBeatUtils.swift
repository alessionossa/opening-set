import Foundation

struct TrackTimingConstRegion: Equatable, Sendable {
    var firstBeatFrame: Int
    var beatLengthFrames: Double
}

struct TrackTimingConstBPMResult: Equatable, Sendable {
    var bpm: Double
    var firstBeatFrame: Int
}

struct TrackTimingBeatUtils: Sendable {
    private static let maxSecondsPhaseError = 0.025
    private static let maxSecondsPhaseErrorSum = 0.1
    private static let maxOutliersCount = 1
    private static let minimumRegionBeatCount = 16

    func calculateAverageBPM(
        numberOfBeats: Int,
        sampleRate: Double,
        lowerFrame: Int,
        upperFrame: Int
    ) -> Double? {
        guard numberOfBeats >= 1,
              sampleRate.isFinite,
              sampleRate > 0,
              upperFrame > lowerFrame else {
            return nil
        }

        let frameDistance = Double(upperFrame - lowerFrame)
        return 60 * Double(numberOfBeats) * sampleRate / frameDistance
    }

    func retrieveConstRegions(
        coarseBeatFrames: [Int],
        sampleRate: Double
    ) -> [TrackTimingConstRegion] {
        guard sampleRate.isFinite, sampleRate > 0, coarseBeatFrames.count >= 2 else {
            return []
        }

        let beats = coarseBeatFrames
        let maxPhaseError = Self.maxSecondsPhaseError * sampleRate
        let maxPhaseErrorSum = Self.maxSecondsPhaseErrorSum * sampleRate

        var leftIndex = 0
        var rightIndex = beats.count - 1
        var constantRegions: [TrackTimingConstRegion] = []
        constantRegions.reserveCapacity(32)

        while leftIndex < beats.count - 1 {
            if rightIndex <= leftIndex {
                break
            }

            let beatSpan = rightIndex - leftIndex
            guard beatSpan > 0 else {
                break
            }

            let meanBeatLength = Double(beats[rightIndex] - beats[leftIndex]) / Double(beatSpan)
            var outliersCount = 0
            var ironedBeat = Double(beats[leftIndex])
            var phaseErrorSum = 0.0
            var i = leftIndex + 1

            while i <= rightIndex {
                ironedBeat += meanBeatLength
                let phaseError = ironedBeat - Double(beats[i])
                phaseErrorSum += phaseError

                if abs(phaseError) > maxPhaseError {
                    outliersCount += 1
                    if outliersCount > Self.maxOutliersCount || i == leftIndex + 1 {
                        break
                    }
                }

                if abs(phaseErrorSum) > maxPhaseErrorSum {
                    break
                }

                i += 1
            }

            if i > rightIndex {
                var regionBorderError = 0.0
                if rightIndex > leftIndex + 2 {
                    let firstBeatLength = Double(beats[leftIndex + 1] - beats[leftIndex])
                    let lastBeatLength = Double(beats[rightIndex] - beats[rightIndex - 1])
                    regionBorderError = abs(firstBeatLength + lastBeatLength - (2 * meanBeatLength))
                }

                if regionBorderError < (maxPhaseError / 2) {
                    constantRegions.append(
                        TrackTimingConstRegion(
                            firstBeatFrame: beats[leftIndex],
                            beatLengthFrames: meanBeatLength
                        )
                    )
                    leftIndex = rightIndex
                    rightIndex = beats.count - 1
                    continue
                }
            }

            rightIndex -= 1
        }

        constantRegions.append(
            TrackTimingConstRegion(
                firstBeatFrame: beats.last ?? 0,
                beatLengthFrames: 0
            )
        )
        return constantRegions
    }

    func makeConstBPM(
        constantRegions: [TrackTimingConstRegion],
        sampleRate: Double
    ) -> TrackTimingConstBPMResult? {
        guard sampleRate.isFinite,
              sampleRate > 0,
              constantRegions.count >= 2 else {
            return nil
        }

        var midRegionIndex = 0
        var longestRegionLength = 0.0
        var longestRegionBeatLength = 0.0

        for index in 0..<(constantRegions.count - 1) {
            let length = Double(constantRegions[index + 1].firstBeatFrame - constantRegions[index].firstBeatFrame)
            if length > longestRegionLength {
                longestRegionLength = length
                longestRegionBeatLength = constantRegions[index].beatLengthFrames
                midRegionIndex = index
            }
        }

        guard longestRegionLength > 0,
              longestRegionBeatLength > 0 else {
            return nil
        }

        var longestRegionNumberOfBeats = Int((longestRegionLength / longestRegionBeatLength) + 0.5)
        guard longestRegionNumberOfBeats > 0 else {
            return nil
        }
        var longestRegionBeatLengthMin = longestRegionBeatLength -
            ((Self.maxSecondsPhaseError * sampleRate) / Double(longestRegionNumberOfBeats))
        var longestRegionBeatLengthMax = longestRegionBeatLength +
            ((Self.maxSecondsPhaseError * sampleRate) / Double(longestRegionNumberOfBeats))

        var startRegionIndex = midRegionIndex

        if midRegionIndex > 0 {
            for index in 0..<midRegionIndex {
                let length = Double(constantRegions[index + 1].firstBeatFrame - constantRegions[index].firstBeatFrame)
                let regionBeatLength = constantRegions[index].beatLengthFrames
                guard regionBeatLength > 0 else {
                    continue
                }
                let numberOfBeats = Int((length / regionBeatLength) + 0.5)
                if numberOfBeats < Self.minimumRegionBeatCount {
                    continue
                }

                let thisMin = constantRegions[index].beatLengthFrames -
                    ((Self.maxSecondsPhaseError * sampleRate) / Double(numberOfBeats))
                let thisMax = constantRegions[index].beatLengthFrames +
                    ((Self.maxSecondsPhaseError * sampleRate) / Double(numberOfBeats))

                if longestRegionBeatLength > thisMin && longestRegionBeatLength < thisMax {
                    let newLongestRegionLength = Double(
                        constantRegions[midRegionIndex + 1].firstBeatFrame - constantRegions[index].firstBeatFrame
                    )

                    let beatLengthMin = max(longestRegionBeatLengthMin, thisMin)
                    let beatLengthMax = min(longestRegionBeatLengthMax, thisMax)

                    let maxNumberOfBeats = Int((newLongestRegionLength / beatLengthMin).rounded())
                    let minNumberOfBeats = Int((newLongestRegionLength / beatLengthMax).rounded())
                    if minNumberOfBeats != maxNumberOfBeats {
                        continue
                    }

                    let resolvedBeats = minNumberOfBeats
                    guard resolvedBeats > 0 else {
                        continue
                    }

                    let newBeatLength = newLongestRegionLength / Double(resolvedBeats)
                    if newBeatLength > longestRegionBeatLengthMin &&
                        newBeatLength < longestRegionBeatLengthMax {
                        longestRegionLength = newLongestRegionLength
                        longestRegionBeatLength = newBeatLength
                        longestRegionNumberOfBeats = resolvedBeats
                        longestRegionBeatLengthMin = longestRegionBeatLength -
                            ((Self.maxSecondsPhaseError * sampleRate) / Double(longestRegionNumberOfBeats))
                        longestRegionBeatLengthMax = longestRegionBeatLength +
                            ((Self.maxSecondsPhaseError * sampleRate) / Double(longestRegionNumberOfBeats))
                        startRegionIndex = index
                        break
                    }
                }
            }
        }

        if midRegionIndex + 1 < constantRegions.count - 1 {
            for index in stride(from: constantRegions.count - 2, to: midRegionIndex, by: -1) {
                let length = Double(constantRegions[index + 1].firstBeatFrame - constantRegions[index].firstBeatFrame)
                let regionBeatLength = constantRegions[index].beatLengthFrames
                guard regionBeatLength > 0 else {
                    continue
                }
                let numberOfBeats = Int((length / regionBeatLength) + 0.5)
                if numberOfBeats < Self.minimumRegionBeatCount {
                    continue
                }

                let thisMin = constantRegions[index].beatLengthFrames -
                    ((Self.maxSecondsPhaseError * sampleRate) / Double(numberOfBeats))
                let thisMax = constantRegions[index].beatLengthFrames +
                    ((Self.maxSecondsPhaseError * sampleRate) / Double(numberOfBeats))

                if longestRegionBeatLength > thisMin && longestRegionBeatLength < thisMax {
                    let newLongestRegionLength = Double(
                        constantRegions[index + 1].firstBeatFrame - constantRegions[startRegionIndex].firstBeatFrame
                    )

                    let beatLengthMin = max(longestRegionBeatLengthMin, thisMin)
                    let beatLengthMax = min(longestRegionBeatLengthMax, thisMax)

                    let maxNumberOfBeats = Int((newLongestRegionLength / beatLengthMin).rounded())
                    let minNumberOfBeats = Int((newLongestRegionLength / beatLengthMax).rounded())
                    if minNumberOfBeats != maxNumberOfBeats {
                        continue
                    }

                    let resolvedBeats = minNumberOfBeats
                    guard resolvedBeats > 0 else {
                        continue
                    }

                    let newBeatLength = newLongestRegionLength / Double(resolvedBeats)
                    if newBeatLength > longestRegionBeatLengthMin &&
                        newBeatLength < longestRegionBeatLengthMax {
                        longestRegionLength = newLongestRegionLength
                        longestRegionBeatLength = newBeatLength
                        longestRegionNumberOfBeats = resolvedBeats
                        break
                    }
                }
            }
        }

        longestRegionBeatLengthMin = longestRegionBeatLength -
            ((Self.maxSecondsPhaseError * sampleRate) / Double(longestRegionNumberOfBeats))
        longestRegionBeatLengthMax = longestRegionBeatLength +
            ((Self.maxSecondsPhaseError * sampleRate) / Double(longestRegionNumberOfBeats))

        let minRoundBPM = 60 * sampleRate / longestRegionBeatLengthMax
        let maxRoundBPM = 60 * sampleRate / longestRegionBeatLengthMin
        let centerBPM = 60 * sampleRate / longestRegionBeatLength
        let roundedBPM = roundBPMWithinRange(
            minBPM: minRoundBPM,
            centerBPM: centerBPM,
            maxBPM: maxRoundBPM
        )
        guard roundedBPM.isFinite, roundedBPM > 0 else {
            return nil
        }

        let roundedBeatLength = 60 * sampleRate / roundedBPM
        var firstBeatFrame = positiveModulo(
            Double(constantRegions[startRegionIndex].firstBeatFrame),
            roundedBeatLength
        )
        if !firstBeatFrame.isFinite {
            firstBeatFrame = 0
        }

        return TrackTimingConstBPMResult(
            bpm: roundedBPM,
            firstBeatFrame: Int(firstBeatFrame.rounded())
        )
    }

    func adjustPhase(
        firstBeatFrame: Int,
        bpm: Double,
        sampleRate: Double,
        coarseBeatFrames: [Int]
    ) -> Int {
        guard bpm.isFinite,
              bpm > 0,
              sampleRate.isFinite,
              sampleRate > 0,
              !coarseBeatFrames.isEmpty else {
            return firstBeatFrame
        }

        let beatLength = 60 * sampleRate / bpm
        guard beatLength.isFinite, beatLength > 0 else {
            return firstBeatFrame
        }

        let startOffset = positiveModulo(Double(firstBeatFrame), beatLength)
        let acceptedDistance = Self.maxSecondsPhaseError * sampleRate

        var offsetAdjust = 0.0
        var offsetAdjustCount = 0.0

        for beatFrame in coarseBeatFrames {
            var offset = positiveModulo(Double(beatFrame) - startOffset, beatLength)
            if offset > beatLength / 2 {
                offset -= beatLength
            }

            if abs(offset) < acceptedDistance {
                offsetAdjust += offset
                offsetAdjustCount += 1
            }
        }

        guard offsetAdjustCount > 0 else {
            return firstBeatFrame
        }

        let averageAdjust = offsetAdjust / offsetAdjustCount
        return Int((Double(firstBeatFrame) + averageAdjust).rounded())
    }

    func roundBPMWithinRange(
        minBPM: Double,
        centerBPM: Double,
        maxBPM: Double
    ) -> Double {
        if let snapped = trySnap(minBPM: minBPM, centerBPM: centerBPM, maxBPM: maxBPM, fraction: 1) {
            return snapped
        }

        if centerBPM < 85,
           let snapped = trySnap(minBPM: minBPM, centerBPM: centerBPM, maxBPM: maxBPM, fraction: 2) {
            return snapped
        }

        if centerBPM > 127,
           let snapped = trySnap(minBPM: minBPM, centerBPM: centerBPM, maxBPM: maxBPM, fraction: (2 / 3)) {
            return snapped
        }

        if let snapped = trySnap(minBPM: minBPM, centerBPM: centerBPM, maxBPM: maxBPM, fraction: 3) {
            return snapped
        }

        if let snapped = trySnap(minBPM: minBPM, centerBPM: centerBPM, maxBPM: maxBPM, fraction: 12) {
            return snapped
        }

        return centerBPM
    }

    func trySnap(
        minBPM: Double,
        centerBPM: Double,
        maxBPM: Double,
        fraction: Double
    ) -> Double? {
        guard fraction.isFinite, fraction != 0 else {
            return nil
        }

        let snapped = (centerBPM * fraction).rounded() / fraction
        if snapped > minBPM && snapped < maxBPM {
            return snapped
        }
        return nil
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
