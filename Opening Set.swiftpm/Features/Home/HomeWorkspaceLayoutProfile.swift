import SwiftUI

struct HomeWorkspaceLayoutProfile: Equatable {
    enum Density: Equatable {
        case standard
        case compact
    }

    let size: CGSize
    let isLandscape: Bool
    let density: Density

    init(size: CGSize) {
        self.size = size
        self.isLandscape = size.width > size.height
        self.density = Self.resolveDensity(size: size)
    }

    static let `default` = HomeWorkspaceLayoutProfile(
        size: CGSize(width: 1366, height: 1024)
    )

    var isCompact: Bool {
        density == .compact
    }

    var prefersHorizontalDeckLayout: Bool {
        isLandscape
    }

    var prefersCondensedTopOverlay: Bool {
        isCompact || size.height < 900
    }

    var controlScale: CGFloat {
        switch density {
        case .standard:
            1
        case .compact:
            0.8
        }
    }

    var workspaceInsets: EdgeInsets {
        let horizontalPadding: CGFloat
        let verticalPadding: CGFloat

        switch density {
        case .standard:
            horizontalPadding = 10
            verticalPadding = 6
        case .compact:
            horizontalPadding = 6
            verticalPadding = 4
        }

        return EdgeInsets(
            top: verticalPadding,
            leading: horizontalPadding,
            bottom: verticalPadding,
            trailing: horizontalPadding
        )
    }

    var topOverlayHorizontalPadding: CGFloat {
        switch density {
        case .standard:
            14
        case .compact:
            11
        }
    }

    var topOverlayTopPadding: CGFloat {
        switch density {
        case .standard:
            8
        case .compact:
            6
        }
    }

    var topOverlayBottomPadding: CGFloat {
        switch density {
        case .standard:
            10
        case .compact:
            7
        }
    }

    var bottomOverlayHorizontalPadding: CGFloat {
        topOverlayHorizontalPadding
    }

    var bottomOverlayTopPadding: CGFloat {
        switch density {
        case .standard:
            8
        case .compact:
            6
        }
    }

    var bottomOverlayBottomPadding: CGFloat {
        switch density {
        case .standard:
            10
        case .compact:
            8
        }
    }

    var deckSectionSpacing: CGFloat {
        scaled(8, minimum: 4)
    }

    var shellContentPadding: CGFloat {
        scaled(6, minimum: 3)
    }

    var deckPanelPadding: CGFloat {
        scaled(8, minimum: 5)
    }

    var deckPanelVerticalSpacing: CGFloat {
        scaled(12, minimum: 7)
    }

    var mixerPreferredWidthRatio: CGFloat {
        switch density {
        case .standard:
            0.24
        case .compact:
            0.27
        }
    }

    var mixerMinWidth: CGFloat {
        switch density {
        case .standard:
            248
        case .compact:
            190
        }
    }

    var mixerMaxWidth: CGFloat {
        switch density {
        case .standard:
            340
        case .compact:
            284
        }
    }

    var minimumDeckPanelWidth: CGFloat {
        switch density {
        case .standard:
            238
        case .compact:
            180
        }
    }

    var jogWheelDiameter: CGFloat {
        switch density {
        case .standard:
            184
        case .compact:
            132
        }
    }

    var jogWheelMinimumDiameter: CGFloat {
        switch density {
        case .standard:
            150
        case .compact:
            116
        }
    }

    var jogWheelMaximumDiameter: CGFloat {
        switch density {
        case .standard:
            260
        case .compact:
            192
        }
    }

    var tempoSliderSize: CGSize {
        switch density {
        case .standard:
            CGSize(width: 58, height: 188)
        case .compact:
            CGSize(width: 44, height: 138)
        }
    }

    var tempoSliderWidth: CGFloat {
        tempoSliderSize.width
    }

    var tempoSliderJogSpacing: CGFloat {
        scaled(10, minimum: 6)
    }

    var mixerEQKnobSize: CGFloat {
        switch density {
        case .standard:
            52
        case .compact:
            40
        }
    }

    var mixerLevelFaderSize: CGSize {
        switch density {
        case .standard:
            CGSize(width: 56, height: 166)
        case .compact:
            CGSize(width: 46, height: 108)
        }
    }

    var waveformZoomHeight: CGFloat {
        switch density {
        case .standard:
            84
        case .compact:
            52
        }
    }

    var waveformOverviewHeight: CGFloat {
        switch density {
        case .standard:
            42
        case .compact:
            26
        }
    }

    var waveformPhraseFontSize: CGFloat {
        switch density {
        case .standard:
            9
        case .compact:
            8
        }
    }

    var waveformPlaceholderScale: CGFloat {
        switch density {
        case .standard:
            1
        case .compact:
            0.82
        }
    }

    func scaled(_ base: CGFloat, minimum: CGFloat? = nil) -> CGFloat {
        let scaledValue = base * controlScale
        guard let minimum else {
            return scaledValue
        }

        return max(minimum, scaledValue)
    }

    private static func resolveDensity(size: CGSize) -> Density {
        let isLandscape = size.width > size.height

        if isLandscape {
            if size.height <= 840 || size.width <= 1180 {
                return .compact
            }

            return .standard
        }
        
        if size.width <= 700 {
            return .compact
        }

        return .standard
    }
}

private struct HomeWorkspaceLayoutProfileKey: EnvironmentKey {
    static let defaultValue = HomeWorkspaceLayoutProfile.default
}

extension EnvironmentValues {
    var homeWorkspaceLayoutProfile: HomeWorkspaceLayoutProfile {
        get { self[HomeWorkspaceLayoutProfileKey.self] }
        set { self[HomeWorkspaceLayoutProfileKey.self] = newValue }
    }
}
