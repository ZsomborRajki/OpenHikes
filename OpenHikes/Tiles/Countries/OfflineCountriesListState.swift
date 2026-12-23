//
//  OfflineCountriesListState.swift
//  OpenHikes
//
//  What *Offline Maps*' list holds while it is up. A turn of the phone builds
//  the list again in another host, the sheet or the side panel, and its own
//  `@State` would go with the old one. So ``SheetPresentation`` keeps this
//  while the screen is on the stack (``SheetRetained``). In Settings it is the
//  screen's own.
//

import Foundation
import Observation

@Observable
final class OfflineCountriesListState: SheetSession {
    /// Non-isolated so releasing the last reference never requires proving
    /// we're on the main actor — see ``LocationManager``'s deinit for why.
    nonisolated deinit { /* intentionally empty */ }

    /// What is typed in the search field.
    var query = ""
    /// The order the hiker picked, or `nil` for the one the list opens in
    /// (``OfflineCountrySort/inForce(chosen:hasPosition:)``). The menu's haptic
    /// answers this, because the order in force also moves as the position is
    /// first read.
    private(set) var chosenSort: OfflineCountrySort?
    /// The split countries open in the list.
    var expanded: Set<String> = []
    /// The directory the list is drawn from, which a new host draws while it
    /// prepares its own.
    let directories: OfflineCountryDirectoryCache

    init(directories: OfflineCountryDirectoryCache = OfflineCountryDirectoryCache()) {
        self.directories = directories
    }

    /// Puts the list in `sort`. Picking the order already in force, `current`,
    /// chooses nothing.
    func choose(_ sort: OfflineCountrySort, over current: OfflineCountrySort) {
        guard sort != current else { return }
        chosenSort = sort
    }

    /// Clears a search that would hide the area `id`, chosen on the map, or
    /// that may, where there is no directory yet to tell.
    func clearSearch(hiding id: String) {
        let asked = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !asked.isEmpty,
              directories.directory?.areas(matching: asked).contains(where: { $0.id == id }) != true
        else { return }
        query = ""
    }

    /// Nothing: this is only what the hiker chose, and the directory is
    /// prepared by the screen.
    func end() { /* intentionally empty */ }
}
