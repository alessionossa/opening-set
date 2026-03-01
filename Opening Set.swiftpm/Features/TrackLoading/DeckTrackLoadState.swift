import Foundation

enum DeckTrackLoadState: Equatable, Sendable {
    case idle
    case loading(sourceKind: TrackSourceKind)
    case failed(message: String)

    var isLoading: Bool {
        if case .loading = self {
            return true
        }
        return false
    }

    var failureMessage: String? {
        if case .failed(let message) = self {
            return message
        }
        return nil
    }

    var loadingMessage: String? {
        switch self {
        case .idle:
            return nil
        case .loading(let sourceKind):
            switch sourceKind {
            case .bundledSample:
                return "Loading bundled sample..."
            case .localLibrary:
                return "Loading local track..."
            }
        case .failed:
            return nil
        }
    }
}
