import SwiftUI

public struct AppRootView: View {
    @State private var homeFeatureContainer: HomeFeatureContainer

    public init(container: AppContainer) {
        let homeFeatureContainer = container.makeHomeFeatureContainer()
        _homeFeatureContainer = State(
            initialValue: homeFeatureContainer
        )
    }

    public var body: some View {
        LessonShellView(homeContainer: homeFeatureContainer)
    }
}

#Preview {
    AppRootView(container: .preview())
}
