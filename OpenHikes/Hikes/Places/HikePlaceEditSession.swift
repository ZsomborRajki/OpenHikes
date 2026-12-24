//
//  HikePlaceEditSession.swift
//  OpenHikes
//
//  *Edit Place* over a place's screen, kept by ``SheetPresentation`` while that
//  screen is on the stack: a turn of the phone replaces the screen and the form
//  it presents, and the new screen presents the form again from this.
//

import Observation

@Observable
final class HikePlaceEditSession: SheetSession {
    /// What the form has been told, and `nil` while it is closed. A new one for
    /// each *Edit*, so a cancelled form leaves nothing for the next.
    var edit: HikePlaceDraft?
    /// Set when *Save* was refused. The form stays up as the hiker left it, so
    /// *Save* again is the retry.
    var refusal: HikePlaceRefusal?

    /// Takes the form down with its screen, which is drawn from this once more
    /// on its way out.
    func end() {
        edit = nil
    }
}
