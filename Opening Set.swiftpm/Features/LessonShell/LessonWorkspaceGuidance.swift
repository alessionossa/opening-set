import Foundation

enum LessonWorkspaceGuidanceTarget: Hashable, Sendable {
    case trackLoadButton(deckID: DeckID)
    case bpmStatus(deckID: DeckID)
    case playButton(deckID: DeckID)
    case syncButton(deckID: DeckID)
    case tempoSlider(deckID: DeckID)
    case eqKnob(deckID: DeckID, band: MixerEQBand)
    case crossfader
}

struct LessonWorkspaceGuidance: Equatable, Sendable {
    var instruction: String
    var target: LessonWorkspaceGuidanceTarget
    var secondaryTargets: [LessonWorkspaceGuidanceTarget] = []

    var targets: [LessonWorkspaceGuidanceTarget] {
        var resolvedTargets: [LessonWorkspaceGuidanceTarget] = [target]
        for secondaryTarget in secondaryTargets where !resolvedTargets.contains(secondaryTarget) {
            resolvedTargets.append(secondaryTarget)
        }
        return resolvedTargets
    }
}

enum LessonWorkspaceGuidanceMapper {
    static func guidance(for requirement: LessonRequirement) -> LessonWorkspaceGuidance {
        switch requirement {
        case .trackLoaded(let deckID):
            return LessonWorkspaceGuidance(
                instruction: requirement.instruction,
                target: .trackLoadButton(deckID: deckID)
            )
        case .bpmAnalyzed(let deckID):
            return LessonWorkspaceGuidance(
                instruction: requirement.instruction,
                target: .bpmStatus(deckID: deckID)
            )
        case .deckPlaying(let deckID):
            return LessonWorkspaceGuidance(
                instruction: requirement.instruction,
                target: .playButton(deckID: deckID)
            )
        case .bpmAligned:
            return LessonWorkspaceGuidance(
                instruction: requirement.instruction,
                target: .tempoSlider(deckID: .deckB),
                secondaryTargets: [.syncButton(deckID: .deckB)]
            )
        case .eqBandInRange(let deckID, let band, _):
            return LessonWorkspaceGuidance(
                instruction: requirement.instruction,
                target: .eqKnob(deckID: deckID, band: band)
            )
        case .crossfaderInRange:
            return LessonWorkspaceGuidance(
                instruction: requirement.instruction,
                target: .crossfader
            )
        }
    }
}
