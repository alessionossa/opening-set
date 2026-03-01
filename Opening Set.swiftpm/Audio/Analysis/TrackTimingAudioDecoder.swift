import AVFoundation
import Foundation

struct DecodedTrackTimingAudio: Equatable, Sendable {
    var sampleRate: Double
    var samples: [Float]

    var duration: TimeInterval {
        guard sampleRate.isFinite, sampleRate > 0 else {
            return 0
        }
        return Double(samples.count) / sampleRate
    }
}

protocol TrackTimingAudioDecoding: Sendable {
    func decodeMonoAudio(from fileURL: URL, trackID: Track.ID) throws -> DecodedTrackTimingAudio
}

struct AVFoundationTrackTimingAudioDecoder: TrackTimingAudioDecoding {
    private let framesPerBuffer: AVAudioFrameCount
    private let targetSampleRate: Double
    private let minimumSampleRate: Double

    init(
        framesPerBuffer: AVAudioFrameCount = 4_096,
        targetSampleRate: Double = 11_025,
        minimumSampleRate: Double = 8_000
    ) {
        self.framesPerBuffer = max(512, framesPerBuffer)
        self.targetSampleRate = max(8_000, targetSampleRate)
        self.minimumSampleRate = max(4_000, minimumSampleRate)
    }

    func decodeMonoAudio(from fileURL: URL, trackID: Track.ID) throws -> DecodedTrackTimingAudio {
        do {
            let audioFile = try AVAudioFile(
                forReading: fileURL,
                commonFormat: .pcmFormatFloat32,
                interleaved: false
            )
            let processingFormat = audioFile.processingFormat

            guard processingFormat.sampleRate.isFinite, processingFormat.sampleRate > 0 else {
                throw TrackTimingAnalysisError.decodingFailed(
                    trackID: trackID,
                    message: "Invalid sample rate in decoded buffer."
                )
            }

            let channelCount = Int(processingFormat.channelCount)
            guard channelCount > 0 else {
                throw TrackTimingAnalysisError.decodingFailed(
                    trackID: trackID,
                    message: "Decoded audio has no channels."
                )
            }

            var monoSamples: [Float] = []
            monoSamples.reserveCapacity(max(0, Int(audioFile.length)))

            while audioFile.framePosition < audioFile.length {
                let remainingFrames = AVAudioFrameCount(audioFile.length - audioFile.framePosition)
                let frameCount = min(framesPerBuffer, remainingFrames)

                guard let buffer = AVAudioPCMBuffer(
                    pcmFormat: processingFormat,
                    frameCapacity: frameCount
                ) else {
                    throw TrackTimingAnalysisError.decodingFailed(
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
                    throw TrackTimingAnalysisError.decodingFailed(
                        trackID: trackID,
                        message: "Decoded buffer has no float channel data."
                    )
                }

                let inverseChannelCount = 1 / Float(channelCount)
                for frame in 0..<decodedFrameCount {
                    var mixedSample: Float = 0
                    for channel in 0..<channelCount {
                        mixedSample += channelData[channel][frame]
                    }
                    monoSamples.append(mixedSample * inverseChannelCount)
                }
            }

            guard !monoSamples.isEmpty else {
                throw TrackTimingAnalysisError.decodingFailed(
                    trackID: trackID,
                    message: "Decoded sample output is empty."
                )
            }

            let sourceSampleRate = processingFormat.sampleRate
            let desiredSampleRate = max(minimumSampleRate, min(sourceSampleRate, targetSampleRate))
            let resampled: [Float]
            let sampleRate: Double
            if abs(sourceSampleRate - desiredSampleRate) >= 0.5 {
                resampled = resampleLinear(
                    monoSamples,
                    from: sourceSampleRate,
                    to: desiredSampleRate
                )
                sampleRate = desiredSampleRate
            } else {
                resampled = monoSamples
                sampleRate = sourceSampleRate
            }

            guard !resampled.isEmpty else {
                throw TrackTimingAnalysisError.decodingFailed(
                    trackID: trackID,
                    message: "Resampled output is empty."
                )
            }

            return DecodedTrackTimingAudio(
                sampleRate: sampleRate,
                samples: sanitize(resampled)
            )
        } catch let trackTimingError as TrackTimingAnalysisError {
            throw trackTimingError
        } catch {
            throw TrackTimingAnalysisError.decodingFailed(
                trackID: trackID,
                message: error.localizedDescription
            )
        }
    }

    private func sanitize(_ samples: [Float]) -> [Float] {
        samples.map { sample in
            sample.isFinite ? sample : 0
        }
    }

    private func resampleLinear(
        _ samples: [Float],
        from sourceSampleRate: Double,
        to targetSampleRate: Double
    ) -> [Float] {
        guard !samples.isEmpty,
              sourceSampleRate.isFinite,
              targetSampleRate.isFinite,
              sourceSampleRate > 0,
              targetSampleRate > 0 else {
            return samples
        }

        let ratio = sourceSampleRate / targetSampleRate
        let outputCount = max(1, Int((Double(samples.count) / ratio).rounded(.toNearestOrAwayFromZero)))
        if outputCount <= 1 {
            return [samples[0]]
        }

        var output: [Float] = []
        output.reserveCapacity(outputCount)

        for outputIndex in 0..<outputCount {
            let position = Double(outputIndex) * ratio
            let leftIndex = min(samples.count - 1, max(0, Int(position.rounded(.down))))
            let rightIndex = min(samples.count - 1, leftIndex + 1)
            let blend = Float(position - Double(leftIndex))

            let left = samples[leftIndex]
            let right = samples[rightIndex]
            output.append((left * (1 - blend)) + (right * blend))
        }

        return output
    }
}
