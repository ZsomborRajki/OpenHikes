//
//  WalkShareSession.swift
//  OpenHikes
//
//  Sharing one walk, held where a turn of the phone cannot reach it. A
//  rotation replaces the screen that presents the card, and every `@State`
//  with it, so ``SheetPresentation`` keeps one of these for each walk summary
//  on the stack and ``HikeDetailInteraction`` one for *Share Picture*.
//

import Observation
import OpenHikesData

@Observable
final class WalkShareSession: SheetSession {
    /// Non-isolated for the reason ``LocationManager``'s deinit gives.
    nonisolated deinit { /* intentionally empty */ }

    var isPresented = false
    private(set) var walk: HikeWalk?
    /// `nil` until the walk's drawings have been made.
    var editor: WalkShareEditorModel?
    /// Which *Share* this is. Work begun for a flow that was closed since must
    /// not land its editor in the next one.
    @ObservationIgnored private(set) var generation = 0

    /// A rotation re-presents the flow as it was, but *Share* after closing it
    /// starts over.
    func start(_ walk: HikeWalk) {
        clear()
        self.walk = walk
        isPresented = true
    }

    /// The flow has been closed rather than turned. Called once the cover has
    /// gone, so the editor is not emptied under a card still sliding down.
    func closed() {
        guard !isPresented else { return }
        clear()
    }

    /// Nothing is stopped: the card's picture can still be on its way, and lands
    /// in the card, which goes with this.
    func end() { /* intentionally empty */ }

    private func clear() {
        generation += 1
        editor?.close()
        editor = nil
        walk = nil
    }
}
