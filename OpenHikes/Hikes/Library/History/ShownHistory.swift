//
//  ShownHistory.swift
//  OpenHikes
//
//  Whether the library's list is showing *History*, and the history it
//  shows.
//
//  ``ShownHistory/isOn`` is the *History* button under the library's picker.
//  It is off at every launch, by the owner's decision: a hiker who opened
//  the app to a list without their trails in it would take the library for
//  gone. It is kept here, beside the sheet's path, and not in the list, so a
//  rotation that swaps the sheet for the side panel keeps the list it was
//  showing.
//

import Observation

/// The library's *History* — see the file header.
@MainActor
@Observable
final class ShownHistory {
    /// Whether the library's list is the history.
    var isOn = false
    /// The history, followed by every list that shows it. Its own object, so
    /// that a read landing wakes no view that asks only about the switch.
    let library = ShownLibrary<LibraryHistory>()

    /// Non-isolated so releasing the last reference never requires proving
    /// we're on the main actor — see ``RouteStyle``'s deinit for why.
    nonisolated deinit { /* intentionally empty */ }
}
