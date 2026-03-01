import Foundation

enum LessonFixtureScenario: String, CaseIterable, Identifiable {
    case introStart
    case loadTracksLocked
    case beatmatchReady
    case transitionReady
    case summaryReady
    case lessonCompleted

    var id: String {
        rawValue
    }
}

enum LessonFixtures {
    static let sampleTrackA = Track(
        id: .init(rawValue: "sample.sunrise"),
        title: "Play House - EDM or something",
        artist: "Play House",
        duration: 196,
        bpm: 124.0,
        source: TrackSource(kind: .bundledSample, reference: "Play House - EDM or something.mp3")
    )

    static let sampleTrackB = Track(
        id: .init(rawValue: "sample.neon"),
        title: "Play House - Say Sorry",
        artist: "Play House",
        duration: 212,
        bpm: 124.2,
        source: TrackSource(kind: .bundledSample, reference: "Play House - Say Sorry.mp3")
    )

    static let stepContracts: [LessonStepContract] = [
        LessonStepContract(step: .intro, unlockRequirements: [], completionRequirements: []),
        LessonStepContract(
            step: .loadTracks,
            unlockRequirements: [],
            completionRequirements: [
                .trackLoaded(deck: .deckA),
                .trackLoaded(deck: .deckB)
            ]
        ),
        LessonStepContract(
            step: .deckBasics,
            unlockRequirements: [
                .trackLoaded(deck: .deckA),
                .trackLoaded(deck: .deckB),
                .bpmAnalyzed(deck: .deckA),
                .bpmAnalyzed(deck: .deckB),
                .crossfaderInRange(-1.0 ... -0.9)
            ],
            completionRequirements: [
                .deckPlaying(deck: .deckA)
            ]
        ),
        LessonStepContract(
            step: .beatmatch,
            unlockRequirements: [
                .deckPlaying(deck: .deckA),
                .deckPlaying(deck: .deckB)
            ],
            completionRequirements: [
                .bpmAligned(maxDelta: 0.5)
            ]
        ),
        LessonStepContract(
            step: .eqBalance,
            unlockRequirements: [
                .bpmAligned(maxDelta: 0.5)
            ],
            completionRequirements: [
                .eqBandInRange(deck: .deckB, band: .low, range: 0.25...0.45)
            ]
        ),
        LessonStepContract(
            step: .crossfadeTransition,
            unlockRequirements: [
                .eqBandInRange(deck: .deckB, band: .low, range: 0.25...0.45)
            ],
            completionRequirements: [
                .crossfaderInRange(0.65...1.0)
            ]
        ),
        LessonStepContract(
            step: .summary,
            unlockRequirements: [],
            completionRequirements: []
        )
    ]

    static var initialSnapshot: LessonStateSnapshot {
        snapshot(for: .introStart)
    }

    static func snapshot(for scenario: LessonFixtureScenario) -> LessonStateSnapshot {
        switch scenario {
        case .introStart:
            return introStartSnapshot
        case .loadTracksLocked:
            return loadTracksLockedSnapshot
        case .beatmatchReady:
            return beatmatchReadySnapshot
        case .transitionReady:
            return transitionReadySnapshot
        case .summaryReady:
            return summaryReadySnapshot
        case .lessonCompleted:
            return lessonCompletedSnapshot
        }
    }

    private static var introStartSnapshot: LessonStateSnapshot {
        LessonStateSnapshot(
            deckStates: [
                DeckState(deckID: .deckA),
                DeckState(deckID: .deckB)
            ],
            mixerState: .neutral,
            progress: LessonProgressState(
                flowState: .notStarted,
                currentStep: .intro,
                completedSteps: [],
                lastUnlockedStep: .intro
            ),
            waveformWindows: []
        )
    }

    private static var loadTracksLockedSnapshot: LessonStateSnapshot {
        LessonStateSnapshot(
            deckStates: [
                DeckState(deckID: .deckA),
                DeckState(deckID: .deckB)
            ],
            mixerState: .neutral,
            progress: LessonProgressState(
                flowState: .inProgress,
                currentStep: .loadTracks,
                completedSteps: [.intro],
                lastUnlockedStep: .loadTracks
            ),
            waveformWindows: [
                waveformWindows(deckID: .deckA, currentTime: 0, duration: sampleTrackA.duration),
                waveformWindows(deckID: .deckB, currentTime: 0, duration: sampleTrackB.duration)
            ]
        )
    }

    private static var beatmatchReadySnapshot: LessonStateSnapshot {
        LessonStateSnapshot(
            deckStates: [
                DeckState(
                    deckID: .deckA,
                    loadedTrack: sampleTrackA,
                    transport: DeckTransportState(
                        playbackStatus: .playing,
                        currentTime: 48,
                        cuePoint: 0,
                        bpm: 124.0
                    )
                ),
                DeckState(
                    deckID: .deckB,
                    loadedTrack: sampleTrackB,
                    transport: DeckTransportState(
                        playbackStatus: .playing,
                        currentTime: 32,
                        cuePoint: 0,
                        bpm: 124.2
                    )
                )
            ],
            mixerState: MixerState(crossfader: -0.2),
            progress: LessonProgressState(
                flowState: .inProgress,
                currentStep: .beatmatch,
                completedSteps: [.intro, .loadTracks, .deckBasics],
                lastUnlockedStep: .beatmatch
            ),
            waveformWindows: [
                waveformWindows(deckID: .deckA, currentTime: 48, duration: sampleTrackA.duration),
                waveformWindows(deckID: .deckB, currentTime: 32, duration: sampleTrackB.duration)
            ]
        )
    }

    private static var transitionReadySnapshot: LessonStateSnapshot {
        LessonStateSnapshot(
            deckStates: [
                DeckState(
                    deckID: .deckA,
                    loadedTrack: sampleTrackA,
                    transport: DeckTransportState(
                        playbackStatus: .playing,
                        currentTime: 92,
                        cuePoint: 0,
                        bpm: 124.0
                    )
                ),
                DeckState(
                    deckID: .deckB,
                    loadedTrack: sampleTrackB,
                    transport: DeckTransportState(
                        playbackStatus: .playing,
                        currentTime: 76,
                        cuePoint: 0,
                        bpm: 124.1
                    )
                )
            ],
            mixerState: MixerState(
                crossfader: 0.74,
                channelA: MixerChannelState(lowEQ: 0.68, midEQ: 0.6, highEQ: 0.58),
                channelB: MixerChannelState(lowEQ: 0.34, midEQ: 0.52, highEQ: 0.5)
            ),
            progress: LessonProgressState(
                flowState: .inProgress,
                currentStep: .crossfadeTransition,
                completedSteps: [.intro, .loadTracks, .deckBasics, .beatmatch, .eqBalance],
                lastUnlockedStep: .crossfadeTransition
            ),
            waveformWindows: [
                waveformWindows(deckID: .deckA, currentTime: 92, duration: sampleTrackA.duration),
                waveformWindows(deckID: .deckB, currentTime: 76, duration: sampleTrackB.duration)
            ]
        )
    }

    private static var summaryReadySnapshot: LessonStateSnapshot {
        LessonStateSnapshot(
            deckStates: [
                DeckState(
                    deckID: .deckA,
                    loadedTrack: sampleTrackA,
                    transport: DeckTransportState(
                        playbackStatus: .playing,
                        currentTime: 109,
                        cuePoint: 0,
                        bpm: 124.0
                    )
                ),
                DeckState(
                    deckID: .deckB,
                    loadedTrack: sampleTrackB,
                    transport: DeckTransportState(
                        playbackStatus: .playing,
                        currentTime: 92,
                        cuePoint: 0,
                        bpm: 124.1
                    )
                )
            ],
            mixerState: MixerState(
                crossfader: 0.82,
                channelA: MixerChannelState(lowEQ: 0.61, midEQ: 0.58, highEQ: 0.55),
                channelB: MixerChannelState(lowEQ: 0.36, midEQ: 0.54, highEQ: 0.52)
            ),
            progress: LessonProgressState(
                flowState: .completed,
                currentStep: .summary,
                completedSteps: [.intro, .loadTracks, .deckBasics, .beatmatch, .eqBalance, .crossfadeTransition],
                lastUnlockedStep: .summary
            ),
            waveformWindows: [
                waveformWindows(deckID: .deckA, currentTime: 109, duration: sampleTrackA.duration),
                waveformWindows(deckID: .deckB, currentTime: 92, duration: sampleTrackB.duration)
            ]
        )
    }

    private static var lessonCompletedSnapshot: LessonStateSnapshot {
        LessonStateSnapshot(
            deckStates: [
                DeckState(
                    deckID: .deckA,
                    loadedTrack: sampleTrackA,
                    transport: DeckTransportState(
                        playbackStatus: .playing,
                        currentTime: 120,
                        cuePoint: 0,
                        bpm: 124.0
                    )
                ),
                DeckState(
                    deckID: .deckB,
                    loadedTrack: sampleTrackB,
                    transport: DeckTransportState(
                        playbackStatus: .playing,
                        currentTime: 101,
                        cuePoint: 0,
                        bpm: 124.1
                    )
                )
            ],
            mixerState: MixerState(
                crossfader: 0.9,
                channelA: MixerChannelState(lowEQ: 0.58, midEQ: 0.54, highEQ: 0.5),
                channelB: MixerChannelState(lowEQ: 0.4, midEQ: 0.56, highEQ: 0.54)
            ),
            progress: LessonProgressState(
                flowState: .completed,
                currentStep: .summary,
                completedSteps: [.intro, .loadTracks, .deckBasics, .beatmatch, .eqBalance, .crossfadeTransition],
                lastUnlockedStep: .summary
            ),
            waveformWindows: [
                waveformWindows(deckID: .deckA, currentTime: 120, duration: sampleTrackA.duration),
                waveformWindows(deckID: .deckB, currentTime: 101, duration: sampleTrackB.duration)
            ]
        )
    }

    private static func waveformWindows(
        deckID: DeckID,
        currentTime: TimeInterval,
        duration: TimeInterval
    ) -> DeckWaveformWindowState {
        DeckWaveformWindowState(
            deckID: deckID,
            overview: WaveformWindow(
                kind: .fullTrackOverview,
                startTime: 0,
                duration: duration,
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
    }
}
