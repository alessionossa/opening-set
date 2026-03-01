import Foundation

enum DeckTrackAnalysisState: Equatable, Sendable {
    case idle
    case analyzing
    case ready(analysis: TrackTimingAnalysis, source: TrackTimingAnalysisSource)
    case failed(message: String)

    var isAnalyzing: Bool {
        if case .analyzing = self {
            return true
        }

        return false
    }

    var resolvedAnalysis: TrackTimingAnalysis? {
        if case .ready(let analysis, _) = self {
            return analysis
        }

        return nil
    }

    var failureMessage: String? {
        if case .failed(let message) = self {
            return message
        }

        return nil
    }

    var loadingMessage: String? {
        if case .analyzing = self {
            return "Analyzing BPM and beat-grid..."
        }

        return nil
    }
}
