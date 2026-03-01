import Foundation

enum TutorialStep: String, Codable, CaseIterable, Comparable, Identifiable, Sendable {
    case intro
    case loadTracks
    case deckBasics
    case beatmatch
    case eqBalance
    case crossfadeTransition
    case summary

    var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .intro:
            return "Intro"
        case .loadTracks:
            return "Load Tracks"
        case .deckBasics:
            return "Deck Basics"
        case .beatmatch:
            return "Beatmatch"
        case .eqBalance:
            return "EQ Balance"
        case .crossfadeTransition:
            return "Crossfade Transition"
        case .summary:
            return "Summary"
        }
    }

    var nextStep: TutorialStep? {
        let index = Self.allCases.firstIndex(of: self)
        guard
            let index,
            index < Self.allCases.index(before: Self.allCases.endIndex)
        else {
            return nil
        }
        return Self.allCases[Self.allCases.index(after: index)]
    }

    static var instructionalSteps: [TutorialStep] {
        allCases.filter { $0 != .summary }
    }

    private var sortIndex: Int {
        Self.allCases.firstIndex(of: self) ?? 0
    }

    static func < (lhs: TutorialStep, rhs: TutorialStep) -> Bool {
        lhs.sortIndex < rhs.sortIndex
    }
}
