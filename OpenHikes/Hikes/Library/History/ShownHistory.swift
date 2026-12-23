//
//  ShownHistory.swift
//  OpenHikes
//
//  Whether the library's list is showing *History*, and the history it shows.
//  Kept beside the sheet's path and not in the list, so a rotation that swaps
//  the sheet for the side panel keeps the list it was showing.
//

import Observation

@MainActor
@Observable
final class ShownHistory {
    /// Off at every launch, by the owner's decision: a hiker who opened the app
    /// to a list without their trails in it would take the library for gone.
    var isOn = false
    /// An object of its own, so that a read landing wakes no view that asks
    /// only about the switch.
    let library = ShownLibrary<LibraryHistory>()

    /// Non-isolated so releasing the last reference never requires proving
    /// we're on the main actor — see ``RouteStyle``'s deinit for why.
    nonisolated deinit { /* intentionally empty */ }
}
