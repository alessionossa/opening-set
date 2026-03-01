#if DEBUG
import Foundation

extension WaveformDeckViewModel {
    static func previewIdle(deckID: DeckID) -> WaveformDeckViewModel {
        makePreview(
            deckID: deckID,
            playbackStatus: .paused,
            currentTime: 0,
            isJumpInteracting: false,
            jumpPreviewTime: nil
        )
    }

    static func previewPlaying(deckID: DeckID) -> WaveformDeckViewModel {
        makePreview(
            deckID: deckID,
            playbackStatus: .playing,
            currentTime: 42,
            isJumpInteracting: false,
            jumpPreviewTime: nil
        )
    }

    static func previewJumpInteracting(deckID: DeckID) -> WaveformDeckViewModel {
        makePreview(
            deckID: deckID,
            playbackStatus: .playing,
            currentTime: 74,
            isJumpInteracting: true,
            jumpPreviewTime: 98
        )
    }

    static func previewWaveformScratching(deckID: DeckID) -> WaveformDeckViewModel {
        makePreview(
            deckID: deckID,
            playbackStatus: .paused,
            currentTime: 42,
            isJumpInteracting: false,
            jumpPreviewTime: nil,
            isWaveformScratchInteracting: true
        )
    }

    private static func makePreview(
        deckID: DeckID,
        playbackStatus: DeckPlaybackStatus,
        currentTime: TimeInterval,
        isJumpInteracting: Bool,
        jumpPreviewTime: TimeInterval?,
        isWaveformScratchInteracting: Bool = false
    ) -> WaveformDeckViewModel {
        let track = deckID == .deckA ? LessonFixtures.sampleTrackA : LessonFixtures.sampleTrackB
        let analysis = makeAnalysis(for: track)
        let renderSource = makeRenderSource(for: track)
        let waveformWindowState = DeckWaveformWindowState(
            deckID: deckID,
            overview: WaveformWindow(
                kind: .fullTrackOverview,
                startTime: 0,
                duration: track.duration,
                focusTime: currentTime,
                beatsVisible: WaveformDefaults.defaultOverviewBeatsVisible
            ),
            playingZoom: WaveformWindow(
                kind: .playingZoom,
                startTime: max(
                    0,
                    currentTime - (WaveformDefaults.defaultPlayingZoomFallbackDuration * 0.5)
                ),
                duration: WaveformDefaults.defaultPlayingZoomFallbackDuration,
                focusTime: currentTime,
                beatsVisible: WaveformDefaults.defaultPlayingZoomBeatsVisible
            )
        )

        let viewModel = WaveformDeckViewModel(
            deckID: deckID,
            waveformDataAnalyzer: FixtureWaveformDataService(),
            seekAction: { _ in }
        )

        viewModel.applyPreviewFixture(
            track: track,
            analysis: analysis,
            renderSource: renderSource,
            transport: DeckTransportState(
                playbackStatus: playbackStatus,
                currentTime: currentTime,
                cuePoint: 12,
                bpm: analysis.bpm,
                loopState: LoopState(
                    range: LoopRange(startTime: 84, endTime: 92),
                    isEnabled: true
                )
            ),
            waveformWindowState: waveformWindowState,
            isJumpInteracting: isJumpInteracting,
            jumpPreviewTime: jumpPreviewTime
        )

        if isWaveformScratchInteracting {
            viewModel.beginWaveformScratch()
        }

        return viewModel
    }

    private static func makeRenderSource(for track: Track) -> WaveformMetalRenderSource {
        let sampleRate = 140.0
        let totalSamples = max(1, Int((track.duration * sampleRate).rounded(.up)))

        let samples: [Float] = (0..<totalSamples).map { index in
            let time = Double(index) / sampleRate
            let base = sin(time * 2 * .pi * 1.72)
            let harmonics = sin(time * 2 * .pi * 3.25) * 0.35
            let movement = sin(time * 2 * .pi * 0.18) * 0.4
            return Float((base * 0.58 + harmonics + movement).clamped(to: -1...1))
        }

        let decoded = DecodedWaveformSamples(sampleRate: sampleRate, samples: samples)
        let builder = DefaultWaveformPyramidBuilder(baseSamplesPerBucket: 32)
        let pyramid = (try? builder.build(trackID: track.id, decodedSamples: decoded))
            ?? WaveformDataPyramid(trackID: track.id, sampleRate: sampleRate, totalSampleCount: totalSamples, levels: [])

        return WaveformMetalRenderSource(pyramid: pyramid)
    }

    private static func makeAnalysis(for track: Track) -> TrackTimingAnalysis {
        let bpm = track.bpm ?? 124
        let secondsPerBeat = 60 / bpm
        let totalBeats = max(1, Int((track.duration / secondsPerBeat).rounded(.down)))

        var beatMarkers: [BeatGridMarker] = []
        beatMarkers.reserveCapacity(totalBeats)

        for beatIndex in 0..<totalBeats {
            beatMarkers.append(
                BeatGridMarker(
                    index: beatIndex,
                    time: Double(beatIndex) * secondsPerBeat,
                    isDownbeat: beatIndex % 4 == 0,
                    isPhraseBoundary: beatIndex % 16 == 0
                )
            )
        }

        return TrackTimingAnalysis(
            trackID: track.id,
            bpm: bpm,
            beatMarkers: beatMarkers,
            tempoConfidence: 0.94,
            analysisMethod: .audioDetected
        )
    }
}

private extension Double {
    func clamped(to range: ClosedRange<Double>) -> Double {
        min(max(self, range.lowerBound), range.upperBound)
    }
}
#endif
