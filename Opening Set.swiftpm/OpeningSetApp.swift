import SwiftUI

@main
struct OpeningSetApp: App {
    private let container = AppContainer.live()

    var body: some Scene {
        WindowGroup {
            AppRootView(container: container)
                .preferredColorScheme(.dark)
        }
    }
}
