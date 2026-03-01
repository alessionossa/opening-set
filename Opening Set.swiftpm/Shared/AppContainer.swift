import Foundation

@MainActor
public struct AppContainer {
    let lessonBootstrapProvider: LessonBootstrapProviding
    let audioEngine: any TwoDeckAudioEngine
    let bundledTrackCatalog: any BundledTrackCatalogProviding
    let trackLoader: any TrackLoading
    let trackTimingAnalyzer: any TrackTimingAnalyzing
    let waveformDataAnalyzer: any WaveformDataAnalyzing
    let homeFeatureContainerProvider: HomeFeatureContainerProviding

    init(
        lessonBootstrapProvider: LessonBootstrapProviding = DefaultLessonBootstrapProvider(),
        audioEngineProvider: AudioEngineProviding? = nil,
        trackLoaderProvider: TrackLoadingProviding? = nil,
        trackTimingAnalysisProvider: TrackTimingAnalysisProviding? = nil,
        waveformDataProvider: WaveformDataProviding? = nil,
        bundledTrackCatalog: any BundledTrackCatalogProviding = DefaultBundledTrackCatalog(),
        homeFeatureContainerProvider: HomeFeatureContainerProviding = DefaultHomeFeatureContainerProvider()
    ) {
        self.lessonBootstrapProvider = lessonBootstrapProvider
        self.bundledTrackCatalog = bundledTrackCatalog
        self.homeFeatureContainerProvider = homeFeatureContainerProvider

        let initialSnapshot = lessonBootstrapProvider.makeInitialSnapshot()
        let engineProvider = audioEngineProvider ?? LiveAudioEngineProvider()
        self.audioEngine = engineProvider.makeAudioEngine(
            seedSnapshot: AudioEngineSnapshot(lessonSnapshot: initialSnapshot)
        )

        let activeTrackLoaderProvider = trackLoaderProvider ?? LiveTrackLoadingProvider()
        self.trackLoader = activeTrackLoaderProvider.makeTrackLoader()

        let activeTrackTimingAnalysisProvider = trackTimingAnalysisProvider ?? LiveTrackTimingAnalysisProvider()
        self.trackTimingAnalyzer = activeTrackTimingAnalysisProvider.makeTrackTimingAnalyzer()

        let activeWaveformDataProvider = waveformDataProvider ?? LiveWaveformDataProvider()
        self.waveformDataAnalyzer = activeWaveformDataProvider.makeWaveformDataAnalyzer()
    }

    public static func live() -> AppContainer {
        AppContainer()
    }

    func makeHomeFeatureContainer() -> HomeFeatureContainer {
        homeFeatureContainerProvider.makeHomeFeatureContainer(container: self)
    }
}

protocol AudioEngineProviding {
    @MainActor
    func makeAudioEngine(seedSnapshot: AudioEngineSnapshot) -> any TwoDeckAudioEngine
}

struct LiveAudioEngineProvider: AudioEngineProviding {
    func makeAudioEngine(seedSnapshot: AudioEngineSnapshot) -> any TwoDeckAudioEngine {
        AVFoundationTwoDeckAudioEngine(seedSnapshot: seedSnapshot)
    }
}

protocol TrackLoadingProviding {
    func makeTrackLoader() -> any TrackLoading
}

struct LiveTrackLoadingProvider: TrackLoadingProviding {
    func makeTrackLoader() -> any TrackLoading {
        DefaultTrackLoader()
    }
}

protocol TrackTimingAnalysisProviding {
    func makeTrackTimingAnalyzer() -> any TrackTimingAnalyzing
}

struct LiveTrackTimingAnalysisProvider: TrackTimingAnalysisProviding {
    func makeTrackTimingAnalyzer() -> any TrackTimingAnalyzing {
        DefaultTrackTimingAnalysisService()
    }
}

protocol WaveformDataProviding {
    func makeWaveformDataAnalyzer() -> any WaveformDataAnalyzing
}

struct LiveWaveformDataProvider: WaveformDataProviding {
    func makeWaveformDataAnalyzer() -> any WaveformDataAnalyzing {
        DefaultWaveformDataService()
    }
}

protocol LessonBootstrapProviding {
    func makeInitialSnapshot() -> LessonStateSnapshot
    func makeStepContracts() -> [LessonStepContract]
}

protocol HomeFeatureContainerProviding {
    @MainActor
    func makeHomeFeatureContainer(container: AppContainer) -> HomeFeatureContainer
}

struct DefaultHomeFeatureContainerProvider: HomeFeatureContainerProviding {
    func makeHomeFeatureContainer(container: AppContainer) -> HomeFeatureContainer {
        HomeFeatureContainer(container: container)
    }
}

struct DefaultLessonBootstrapProvider: LessonBootstrapProviding {
    func makeInitialSnapshot() -> LessonStateSnapshot {
        LessonFixtures.snapshot(for: .introStart)
    }

    func makeStepContracts() -> [LessonStepContract] {
        LessonFixtures.stepContracts
    }
}
