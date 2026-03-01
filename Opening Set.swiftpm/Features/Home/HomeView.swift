import SwiftUI
import UniformTypeIdentifiers

struct HomeView: View {
    let container: HomeFeatureContainer
    var guidanceTarget: LessonWorkspaceGuidanceTarget? = nil
    var additionalGuidanceTargets: [LessonWorkspaceGuidanceTarget] = []
    var onRestartClassFromHomePage: (() -> Void)? = nil

    @State private var isSettingsPresented = false
    @State private var isAboutPresented = false
    @State private var showsEngineTick = false
    @State private var showsAdvancedInfoControls = false

    private var viewModel: HomeViewModel {
        container.homeViewModel
    }

    private var headerViewModel: HomeHeaderViewModel {
        container.headerViewModel
    }

    private var deckViewModels: [DeckPanelViewModel] {
        container.deckViewModels
    }

    private var mixerViewModel: MixerPanelViewModel {
        container.mixerViewModel
    }

    private var tickViewModel: EngineTickViewModel {
        container.tickViewModel
    }

    private var bundledTrackSources: [BundledTrackSource] {
        container.bundledTrackSources
    }

    var body: some View {
#if DEBUG
        if SwiftUIDebugOptions.printViewChanges {
            let _ = Self._printChanges()
        }
#endif
        GeometryReader { geometry in
            let layoutProfile = HomeWorkspaceLayoutProfile(size: geometry.size)

            ZStack {
                Color.black
                    .ignoresSafeArea()

                DecksSection(
                    deckViewModels: deckViewModels,
                    mixerViewModel: mixerViewModel,
                    bundledSources: bundledTrackSources,
                    showsAdvancedInfoControls: showsAdvancedInfoControls,
                    presentationStyle: .fullscreen
                )
                .environment(\.homeWorkspaceLayoutProfile, layoutProfile)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(layoutProfile.workspaceInsets)
            }
            .overlayPreferenceValue(HomeWorkspaceGuidanceHighlightAnchorsKey.self) { anchors in
                GeometryReader { proxy in
                    ForEach(resolvedGuidanceTargets, id: \.self) { target in
                        if let anchor = anchors[target] {
                            HomeWorkspaceGuidanceHighlight(frame: proxy[anchor])
                        }
                    }
                }
                .allowsHitTesting(false)
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                topUtilityBar(profile: layoutProfile)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                advancedOverlay(profile: layoutProfile)
            }
        }
        .fileImporter(
            isPresented: fileImporterPresentedBinding(),
            allowedContentTypes: [.audio]
        ) { result in
            handleFileImportResult(result)
        }
        .sheet(isPresented: $isSettingsPresented) {
#if DEBUG
            HomeWorkspaceSettingsSheet(
                showsEngineTick: $showsEngineTick,
                showsAdvancedInfoControls: $showsAdvancedInfoControls,
                onRestartClass: restartClassFromHomePage,
                canAdvanceDebugAction: headerViewModel.canAdvance,
                onAdvanceDebug: {
                    viewModel.advanceIfPossible()
                },
                onResetDebug: {
                    viewModel.resetFixture()
                }
            )
#else
            HomeWorkspaceSettingsSheet(
                showsEngineTick: $showsEngineTick,
                showsAdvancedInfoControls: $showsAdvancedInfoControls,
                onRestartClass: restartClassFromHomePage
            )
#endif
        }
        .sheet(isPresented: $isAboutPresented) {
            HomeWorkspaceAboutSheet()
        }
    }

    private func topUtilityBar(profile: HomeWorkspaceLayoutProfile) -> some View {
        HStack {
            Spacer(minLength: 0)

            HStack(spacing: profile.scaled(8, minimum: 6)) {
                Button {
                    isAboutPresented = true
                } label: {
                    Label("About", systemImage: "info.circle")
                        .labelStyle(.iconOnly)
                        .font(.subheadline.weight(.semibold))
                        .frame(width: profile.scaled(30, minimum: 28), height: profile.scaled(30, minimum: 28))
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.white.opacity(0.82))
                .accessibilityLabel("About")

                Button {
                    isSettingsPresented = true
                } label: {
                    Label("Settings", systemImage: "gearshape")
                        .labelStyle(.iconOnly)
                        .font(.subheadline.weight(.semibold))
                        .frame(width: profile.scaled(30, minimum: 28), height: profile.scaled(30, minimum: 28))
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.white.opacity(0.82))
                .accessibilityLabel("Settings")
            }
            .padding(.horizontal, profile.scaled(10, minimum: 8))
            .padding(.vertical, profile.scaled(6, minimum: 5))
            .background(
                Capsule(style: .continuous)
                    .fill(Color.black.opacity(0.52))
            )
        }
        .padding(.horizontal, profile.topOverlayHorizontalPadding)
        .padding(.top, profile.topOverlayTopPadding)
        .padding(.bottom, profile.scaled(4, minimum: 2))
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private func advancedOverlay(profile: HomeWorkspaceLayoutProfile) -> some View {
        if shouldShowAdvancedOverlay {
            VStack(alignment: .leading, spacing: profile.scaled(8, minimum: 4)) {
                if showsEngineTick {
                    EngineTickLabelView(viewModel: tickViewModel)
                }
            }
            .padding(.horizontal, profile.bottomOverlayHorizontalPadding)
            .padding(.top, profile.bottomOverlayTopPadding)
            .padding(.bottom, profile.bottomOverlayBottomPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.black.opacity(0.64))
            .overlay(alignment: .top) {
                Rectangle()
                    .fill(Color.white.opacity(0.1))
                    .frame(height: 1)
            }
            .environment(\.colorScheme, .dark)
        }
    }

    private var shouldShowAdvancedOverlay: Bool {
        showsEngineTick
    }

    private var resolvedGuidanceTargets: [LessonWorkspaceGuidanceTarget] {
        var targets: [LessonWorkspaceGuidanceTarget] = []
        if let guidanceTarget {
            targets.append(guidanceTarget)
        }
        for target in additionalGuidanceTargets where !targets.contains(target) {
            targets.append(target)
        }
        return targets
    }

    private func fileImporterPresentedBinding() -> Binding<Bool> {
        Binding(
            get: { viewModel.requestedLocalImportDeckID != nil },
            set: { isPresented in
                if !isPresented {
                    viewModel.clearRequestedLocalImportDeckID()
                }
            }
        )
    }

    private func handleFileImportResult(_ result: Result<URL, Error>) {
        guard let deckID = viewModel.requestedLocalImportDeckID else { return }

        switch result {
        case .success(let selectedURL):
            viewModel.loadLocalTrack(from: selectedURL, on: deckID)
        case .failure(let error):
            viewModel.recordLocalFileImportFailure(error, on: deckID)
        }

        viewModel.clearRequestedLocalImportDeckID()
    }

    private func restartClassFromHomePage() {
        if let onRestartClassFromHomePage {
            onRestartClassFromHomePage()
        } else {
            viewModel.restartLessonJourney()
        }
    }
}

#Preview("Load Tracks (Locked)") {
    HomeView(container: .fixture(.loadTracksLocked))
}

#Preview("Beatmatch (Ready)") {
    HomeView(container: .fixture(.beatmatchReady))
}

#Preview("Transition (Ready)") {
    HomeView(container: .fixture(.transitionReady))
}

#Preview("Track Loading (Bundled)") {
    HomeView(
        container: .fixture(
            .loadTracksLocked,
            deckTrackLoadStateByDeckID: [.deckA: .loading(sourceKind: .bundledSample)]
        )
    )
}

#Preview("Track Loading (Local Error)") {
    HomeView(
        container: .fixture(
            .loadTracksLocked,
            deckTrackLoadStateByDeckID: [
                .deckB: .failed(message: TrackLoadingError.unsupportedFormat(fileExtension: "txt").localizedDescription)
            ]
        )
    )
}

#Preview("Track Analysis (Pending)") {
    HomeView(
        container: .fixture(
            .beatmatchReady,
            deckTrackAnalysisStateByDeckID: [.deckA: .analyzing]
        )
    )
}

#Preview("Track Analysis (Ready)") {
    HomeView(
        container: .fixture(
            .beatmatchReady,
            deckTrackAnalysisStateByDeckID: [
                .deckA: .ready(
                    analysis: TrackTimingAnalysis(
                        trackID: LessonFixtures.sampleTrackA.id,
                        bpm: 124,
                        beatMarkers: [
                            BeatGridMarker(index: 0, time: 0, isDownbeat: true, isPhraseBoundary: true),
                            BeatGridMarker(index: 1, time: 0.48, isDownbeat: false, isPhraseBoundary: false),
                            BeatGridMarker(index: 2, time: 0.97, isDownbeat: false, isPhraseBoundary: false),
                            BeatGridMarker(index: 3, time: 1.45, isDownbeat: false, isPhraseBoundary: false)
                        ]
                    ),
                    source: .cache
                )
            ]
        )
    )
}

#Preview("Beatmatch (iPad Pro 12.9 Landscape)") {
    HomeView(container: .fixture(.beatmatchReady))
        .previewDevice(PreviewDevice(rawValue: "iPad Pro (12.9-inch) (6th generation)"))
        .previewInterfaceOrientation(.landscapeLeft)
}

#Preview("Beatmatch (iPad Landscape 1024x768)") {
    HomeView(container: .fixture(.beatmatchReady))
        .previewLayout(.fixed(width: 1024, height: 768))
}

#Preview("Guidance Highlight - Tempo Slider") {
    HomeView(
        container: .fixture(.beatmatchReady),
        guidanceTarget: .tempoSlider(deckID: .deckB),
        additionalGuidanceTargets: [.syncButton(deckID: .deckB)]
    )
    .previewLayout(.fixed(width: 1180, height: 820))
}

#Preview("Guidance Highlight - Crossfader") {
    HomeView(
        container: .fixture(.transitionReady),
        guidanceTarget: .crossfader
    )
    .previewLayout(.fixed(width: 1180, height: 820))
}

#Preview("Beatmatch (iPad Landscape 1194x834)") {
    HomeView(container: .fixture(.beatmatchReady))
        .previewLayout(.fixed(width: 1194, height: 834))
}

#Preview("Beatmatch (iPad Portrait 834x1194)") {
    HomeView(container: .fixture(.beatmatchReady))
        .previewLayout(.fixed(width: 834, height: 1194))
}

#Preview("Beatmatch (iPad Portrait 744x1133)") {
    HomeView(container: .fixture(.beatmatchReady))
        .previewLayout(.fixed(width: 744, height: 1133))
}

private struct HomeWorkspaceSettingsSheet: View {
    @Binding var showsEngineTick: Bool
    @Binding var showsAdvancedInfoControls: Bool
    let onRestartClass: () -> Void
#if DEBUG
    let canAdvanceDebugAction: Bool
    let onAdvanceDebug: () -> Void
    let onResetDebug: () -> Void
#endif

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Advanced Info") {
                    Toggle("Show deck Advanced info buttons", isOn: $showsAdvancedInfoControls)
                    Toggle("Show engine tick", isOn: $showsEngineTick)
                }

                Section("Class") {
                    Button("Restart Class from Home Page", role: .destructive) {
                        onRestartClass()
                        dismiss()
                    }
                }

#if DEBUG
                Section("Debug Actions") {
                    Button("Advance Step (Debug)") {
                        onAdvanceDebug()
                    }
                    .disabled(!canAdvanceDebugAction)

                    Button("Reset Fixture") {
                        onResetDebug()
                    }
                }
#endif
            }
            .navigationTitle("Settings")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        dismiss()
                    }
                }
            }
        }
    }
}

private struct HomeWorkspaceAboutSheet: View {
    @Environment(\.dismiss) private var dismiss

    private static let sampleTrackLicenseURL = URL(string: "https://creativecommons.org/publicdomain/zero/1.0/")!
    private static let playHouseChannelURL = URL(string: "https://www.youtube.com/channel/UCN60LjSYTv1BV3Yiw1cIwJA")!

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(spacing: 14) {
                        Image(systemName: "headphones")
                            .font(.system(size: 36, weight: .semibold))
                            .foregroundStyle(.secondary)

                        Text("Build with love in Copenhagen by Alessio Nossa for Swift Student Challenge 2026")
                            .font(.headline)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 420)
                    }
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 10)
                }

                Section("Sample Music Attribution") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Bundled sample tracks:")
                            .font(.subheadline.weight(.medium))

                        Text("Play House - EDM or Something")
                        Text("Play House - Say Sorry")

                        Text("Created by Play House and released under CC0 1.0 Universal (Public Domain Dedication).")
                            .font(.footnote)
                            .foregroundStyle(.secondary)

                        Link("Play House YouTube Channel", destination: Self.playHouseChannelURL)
                            .font(.footnote)

                        Link("CC0 1.0 Universal License", destination: Self.sampleTrackLicenseURL)
                            .font(.footnote)
                    }
                    .padding(.vertical, 2)
                }

                Section("Acknowledgements") {
                    ForEach(HomeWorkspaceThirdPartyLibrary.all) { library in
                        NavigationLink {
                            HomeWorkspaceLicenseDetailView(library: library)
                        } label: {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(library.name)
                                    .font(.headline)

                                Text(library.projectURL.absoluteString)
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)

                                Text(library.licenseName)
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }
            }
            .navigationTitle("About")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        dismiss()
                    }
                }
            }
        }
    }
}

private struct HomeWorkspaceLicenseDetailView: View {
    let library: HomeWorkspaceThirdPartyLibrary

    private var licenseText: String {
        HomeWorkspaceLicenseTextLoader.load(for: library)
    }

    var body: some View {
        ScrollView {
            Text(licenseText)
                .font(.system(.footnote, design: .monospaced))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .textSelection(.enabled)
        }
        .navigationTitle("\(library.name) License")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct HomeWorkspaceThirdPartyLibrary: Identifiable, Hashable {
    let id: String
    let name: String
    let projectURL: URL
    let licenseName: String
    let licenseFileName: String

    static let all: [HomeWorkspaceThirdPartyLibrary] = [
        HomeWorkspaceThirdPartyLibrary(
            id: "qm-vamp-plugins",
            name: "qm-vamp-plugins",
            projectURL: URL(string: "https://vamp-plugins.org/plugin-doc/qm-vamp-plugins.html")!,
            licenseName: "GNU General Public License v2.0",
            licenseFileName: "qm-vamp-plugins-COPYING.txt"
        ),
        HomeWorkspaceThirdPartyLibrary(
            id: "swift-async-algorithms",
            name: "swift-async-algorithms",
            projectURL: URL(string: "https://github.com/apple/swift-async-algorithms")!,
            licenseName: "Apache License 2.0",
            licenseFileName: "swift-async-algorithms-LICENSE.txt"
        ),
        HomeWorkspaceThirdPartyLibrary(
            id: "swift-collections",
            name: "swift-collections",
            projectURL: URL(string: "https://github.com/apple/swift-collections")!,
            licenseName: "Apache License 2.0",
            licenseFileName: "swift-collections-LICENSE.txt"
        ),
        HomeWorkspaceThirdPartyLibrary(
            id: "Waveform",
            name: "Waveform",
            projectURL: URL(string: "https://github.com/AudioKit/Waveform")!,
            licenseName: "MIT License",
            licenseFileName: "Waveform-LICENSE.txt"
        )
    ]
}

private enum HomeWorkspaceLicenseTextLoader {
    static func load(for library: HomeWorkspaceThirdPartyLibrary) -> String {
        let fileName = library.licenseFileName
        let nsFileName = fileName as NSString
        let baseName = nsFileName.deletingPathExtension
        let fileExtension = nsFileName.pathExtension.isEmpty ? nil : nsFileName.pathExtension

        let candidates: [URL?] = [
            Bundle.main.url(forResource: fileName, withExtension: nil),
            Bundle.main.url(forResource: baseName, withExtension: fileExtension),
            Bundle.main.url(forResource: fileName, withExtension: nil, subdirectory: "ThirdPartyNotices"),
            Bundle.main.url(forResource: baseName, withExtension: fileExtension, subdirectory: "ThirdPartyNotices")
        ]

        guard let url = candidates.compactMap({ $0 }).first else {
            return """
            Unable to load bundled license text for \(library.name).
            Expected resource: \(library.licenseFileName)
            """
        }

        do {
            return try String(contentsOf: url)
        } catch {
            return "Unable to load bundled license text for \(library.name)."
        }
    }
}

#Preview("Workspace Settings Sheet") {
    HomeWorkspaceSettingsSheetPreviewHost()
}

private struct HomeWorkspaceSettingsSheetPreviewHost: View {
    @State private var showsEngineTick = true
    @State private var showsAdvancedInfoControls = true

    var body: some View {
#if DEBUG
        HomeWorkspaceSettingsSheet(
            showsEngineTick: $showsEngineTick,
            showsAdvancedInfoControls: $showsAdvancedInfoControls,
            onRestartClass: {},
            canAdvanceDebugAction: true,
            onAdvanceDebug: {},
            onResetDebug: {}
        )
#else
        HomeWorkspaceSettingsSheet(
            showsEngineTick: $showsEngineTick,
            showsAdvancedInfoControls: $showsAdvancedInfoControls,
            onRestartClass: {}
        )
#endif
    }
}

#Preview("Workspace About Sheet") {
    HomeWorkspaceAboutSheet()
}

#Preview("Workspace License Detail") {
    NavigationStack {
        HomeWorkspaceLicenseDetailView(library: HomeWorkspaceThirdPartyLibrary.all[3])
    }
}
