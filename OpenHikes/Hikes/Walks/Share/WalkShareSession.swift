//
//  WalkShareSession.swift
//  OpenHikes
//
//  Sharing one walk, held where a turn of the phone cannot reach it.
//
//  The screen that presents the card is drawn in the sheet in portrait and in
//  the side panel in landscape, so a rotation replaces it and every `@State`
//  it had. Held there, the card closed on a turn and took the chosen
//  photograph and its framing with it (#795). ``SheetPresentation`` keeps one
//  of these for each walk summary on the stack, and each hike's
//  ``HikeDetailInteraction`` keeps one for *Share Picture*, so the screen in
//  the new host presents the same card again, on the same editor.
//

import Observation
import OpenHikesData

@Observable
final class WalkShareSession {
    /// Non-isolated so releasing the last reference never requires proving
    /// we're on the main actor — see ``LocationManager``'s deinit for why.
    nonisolated deinit { /* intentionally empty */ }

    /// Whether the share flow is up.
    var isPresented = false
    /// The walk the card is about.
    private(set) var walk: HikeWalk?
    /// The card being arranged — its picture, its framing, its layout and
    /// the selected box. `nil` until the walk's drawings have been made.
    var editor: WalkShareEditorModel?
    /// Which *Share* this is. Work begun for a flow that was closed since
    /// must not land its editor in the next one.
    @ObservationIgnored private(set) var generation = 0

    /// *Share*. A rotation re-presents the flow as it was, but a hiker who
    /// closed it and tapped *Share* again starts over, as they always have.
    func start(_ walk: HikeWalk) {
        clear()
        self.walk = walk
        isPresented = true
    }

    /// The flow has been closed rather than turned: the picture goes now
    /// rather than when the screen under it is popped, and work still on its
    /// way lands nowhere. Called once the cover has gone, so the editor is
    /// not emptied under a card still sliding down.
    func closed() {
        guard !isPresented else { return }
        clear()
    }

    private func clear() {
        generation += 1
        editor?.close()
        editor = nil
        walk = nil
    }
}
