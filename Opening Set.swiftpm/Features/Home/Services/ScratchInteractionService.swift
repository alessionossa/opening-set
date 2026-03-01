import Foundation

@MainActor
final class ScratchInteractionService {
    enum InputSource: Hashable, Sendable {
        case jogWheel
        case waveformZoom
    }

    private enum ScratchLifecycleCommand: Sendable {
        case begin(InputSource)
        case end(InputSource)
    }

    private enum ScratchMailboxCommand: Sendable {
        case lifecycle(ScratchLifecycleCommand)
        case target(ScratchTargetContractValue)
    }

    private struct ScratchMailboxState {
        var queue: [ScratchMailboxCommand] = []
    }

    private let audioEngine: any TwoDeckAudioEngine

    private var deckStateProvider: (@MainActor (DeckID) -> DeckState?)?
    private var onCommandApplied: (@MainActor () -> Void)?

    private var scratchMailboxByDeckID: [DeckID: ScratchMailboxState] = [:]
    private var isScratchMailboxProcessingByDeckID: [DeckID: Bool] = [:]
    private var activeScratchSourcesByDeckID: [DeckID: Set<InputSource>] = [:]

    init(audioEngine: any TwoDeckAudioEngine) {
        self.audioEngine = audioEngine
    }

    func configureDeckStateProvider(
        _ provider: @escaping @MainActor (DeckID) -> DeckState?
    ) {
        deckStateProvider = provider
    }

    func configureOnCommandApplied(
        _ onCommandApplied: @escaping @MainActor () -> Void
    ) {
        self.onCommandApplied = onCommandApplied
    }

    func clearState(for deckID: DeckID) {
        scratchMailboxByDeckID[deckID] = ScratchMailboxState()
        isScratchMailboxProcessingByDeckID[deckID] = false
        activeScratchSourcesByDeckID[deckID] = []
    }

    func reset() {
        scratchMailboxByDeckID = [:]
        isScratchMailboxProcessingByDeckID = [:]
        activeScratchSourcesByDeckID = [:]
    }

    func beginDeckScratch(_ deckID: DeckID) {
        beginScratch(on: deckID, source: .jogWheel)
    }

    func updateDeckScratch(_ deckID: DeckID, targetOffsetSeconds: Double) {
        updateScratch(
            on: deckID,
            target: ScratchTargetContractValue(offsetSeconds: targetOffsetSeconds)
        )
    }

    func endDeckScratch(_ deckID: DeckID) {
        endScratch(on: deckID, source: .jogWheel)
    }

    func beginWaveformScratch(_ deckID: DeckID) {
        beginScratch(on: deckID, source: .waveformZoom)
    }

    func updateWaveformScratch(_ deckID: DeckID, target: ScratchTargetContractValue) {
        updateScratch(on: deckID, target: target)
    }

    func endWaveformScratch(_ deckID: DeckID) {
        endScratch(on: deckID, source: .waveformZoom)
    }

    private func beginScratch(on deckID: DeckID, source: InputSource) {
        guard let deckState = deckStateProvider?(deckID), deckState.loadedTrack != nil else {
            return
        }

        enqueueScratchLifecycle(.begin(source), for: deckID)
    }

    private func updateScratch(
        on deckID: DeckID,
        target: ScratchTargetContractValue
    ) {
        guard let deckState = deckStateProvider?(deckID), deckState.loadedTrack != nil else {
            return
        }

        enqueueScratchTarget(target, for: deckID)
    }

    private func endScratch(on deckID: DeckID, source: InputSource) {
        guard let deckState = deckStateProvider?(deckID) else {
            removeScratchSource(source, for: deckID)
            return
        }

        guard deckState.loadedTrack != nil else {
            removeScratchSource(source, for: deckID)
            return
        }

        enqueueScratchLifecycle(.end(source), for: deckID)
    }

    private func removeScratchSource(_ source: InputSource, for deckID: DeckID) {
        var activeSources = activeScratchSourcesByDeckID[deckID] ?? []
        activeSources.remove(source)
        activeScratchSourcesByDeckID[deckID] = activeSources
    }

    private func enqueueScratchLifecycle(
        _ command: ScratchLifecycleCommand,
        for deckID: DeckID
    ) {
        var mailbox = scratchMailboxByDeckID[deckID] ?? ScratchMailboxState()
        mailbox.queue.append(.lifecycle(command))
        scratchMailboxByDeckID[deckID] = mailbox
        processScratchMailboxIfNeeded(for: deckID)
    }

    private func enqueueScratchTarget(
        _ target: ScratchTargetContractValue,
        for deckID: DeckID
    ) {
        var mailbox = scratchMailboxByDeckID[deckID] ?? ScratchMailboxState()
        if let lastCommand = mailbox.queue.last,
           case .target = lastCommand {
            mailbox.queue[mailbox.queue.count - 1] = .target(target)
        } else {
            mailbox.queue.append(.target(target))
        }
        scratchMailboxByDeckID[deckID] = mailbox
        processScratchMailboxIfNeeded(for: deckID)
    }

    private func processScratchMailboxIfNeeded(for deckID: DeckID) {
        guard isScratchMailboxProcessingByDeckID[deckID] != true else {
            return
        }

        isScratchMailboxProcessingByDeckID[deckID] = true
        Task { [weak self] in
            await self?.processScratchMailbox(for: deckID)
        }
    }

    private func processScratchMailbox(for deckID: DeckID) async {
        defer {
            isScratchMailboxProcessingByDeckID[deckID] = false
        }

        while true {
            guard var mailbox = scratchMailboxByDeckID[deckID] else {
                return
            }

            guard let command = mailbox.queue.first else {
                scratchMailboxByDeckID[deckID] = mailbox
                return
            }

            mailbox.queue.removeFirst()
            scratchMailboxByDeckID[deckID] = mailbox

            guard let deckState = deckStateProvider?(deckID), deckState.loadedTrack != nil else {
                clearState(for: deckID)
                continue
            }

            switch command {
            case .lifecycle(let lifecycle):
                switch lifecycle {
                case .begin(let source):
                    var activeSources = activeScratchSourcesByDeckID[deckID] ?? []
                    let insertion = activeSources.insert(source)
                    activeScratchSourcesByDeckID[deckID] = activeSources

                    guard insertion.inserted else {
                        continue
                    }

                    if activeSources.count == 1 {
                        await audioEngine.setScratching(true, on: deckID)
                    }
                case .end(let source):
                    var activeSources = activeScratchSourcesByDeckID[deckID] ?? []
                    let removed = activeSources.remove(source) != nil
                    activeScratchSourcesByDeckID[deckID] = activeSources

                    guard removed else {
                        continue
                    }

                    if activeSources.isEmpty {
                        await audioEngine.setScratching(false, on: deckID)
                    }
                }
            case .target(let target):
                let activeSources = activeScratchSourcesByDeckID[deckID] ?? []
                guard !activeSources.isEmpty else {
                    continue
                }

                await audioEngine.setScratchTarget(target.offsetSeconds, on: deckID)
            }

            onCommandApplied?()
        }
    }
}
