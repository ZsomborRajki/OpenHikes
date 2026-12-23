//
//  TrailPlaceFilter.swift
//  OpenHikes
//
//  Which kinds of place a search looks for, app-wide and on this device: one
//  switch per ``TrailPlaceSymbol`` a search can find.
//
//  - **App-wide and not per drawing**: a hiker who never wants parking pins says
//    so once, and a fresh trail must not ask again.
//  - **What is stored is what was turned off.** An empty store is every kind
//    on, and a kind a later version learns to search for arrives switched on.
//  - **A kind switched off** leaves the request (``TrailPointFinder``), and its
//    pins go (``TrailDraftController/setShowsPlaces(_:of:)``).
//  - **``TrailPlaceFilter/placesShown`` hides and removes nothing.** The
//    trail's places stay on the drawing out of sight, the pill goes, and a save
//    attaches none of them (``TrailDraftSave``).
//  - **``TrailPlaceFilter/photosShown`` is the maker's alone**: the same tap
//    also asks Wikimedia Commons for photographs (``TrailDraftPhotos``). On by
//    default, by the owner's decision.
//

import Foundation
import Observation
import OpenHikesData
import os

@MainActor
@Observable
final class TrailPlaceFilter {
    private static let logger = Logger(subsystem: "OpenHikes", category: "TrailDraft")

    private(set) var hidden: Set<TrailPlaceSymbol>

    /// Whether the maker deals in places at all: its pins, its pill, and what a
    /// save attaches.
    private(set) var placesShown: Bool

    /// Whether the maker's *Search this area* asks for photographs too, and
    /// draws the ones it found.
    private(set) var photosShown: Bool

    /// Where the choice is kept, or `nil` for one that lives only as long as
    /// this object.
    @ObservationIgnored private let defaults: UserDefaults?

    init(defaults: UserDefaults?) {
        self.defaults = defaults
        hidden = defaults.map(Self.load(from:)) ?? []
        // Stored is the switch turned *off*, so an empty store shows places.
        placesShown = !(defaults?.bool(forKey: SettingsKey.trailPlacesHidden) ?? false)
        photosShown = !(defaults?.bool(forKey: SettingsKey.trailPhotosHidden) ?? false)
    }

    nonisolated deinit { /* intentionally empty */ }

    /// The symbols a search asks for. Empty when every switch is off.
    var shown: Set<TrailPlaceSymbol> {
        Set(TrailPointQuery.searchableSymbols).subtracting(hidden)
    }

    func shows(_ symbol: TrailPlaceSymbol) -> Bool {
        !hidden.contains(symbol)
    }

    /// Whether a found place may go on the trail. One that claims no symbol has
    /// no switch to be turned off by.
    func admits(_ place: TrailPlace) -> Bool {
        place.symbol.map(shows) ?? true
    }

    func setShows(_ shows: Bool, _ symbol: TrailPlaceSymbol) {
        guard self.shows(symbol) != shows else { return }
        if shows {
            hidden.remove(symbol)
        } else {
            hidden.insert(symbol)
        }
        save()
    }

    func setPlacesShown(_ shown: Bool) {
        guard placesShown != shown else { return }
        placesShown = shown
        defaults?.set(!shown, forKey: SettingsKey.trailPlacesHidden)
    }

    func setPhotosShown(_ shown: Bool) {
        guard photosShown != shown else { return }
        photosShown = shown
        defaults?.set(!shown, forKey: SettingsKey.trailPhotosHidden)
    }

    // MARK: - Storage

    private func save() {
        // Sorted, so the same choice is the same bytes.
        defaults?.set(hidden.map(\.rawValue).sorted(), forKey: SettingsKey.trailPlaceHiddenSymbols)
    }

    /// Raw values this build does not know are dropped, and never fail the
    /// list.
    private static func load(from defaults: UserDefaults) -> Set<TrailPlaceSymbol> {
        guard let stored = defaults.array(forKey: SettingsKey.trailPlaceHiddenSymbols) else { return [] }
        let names = stored.compactMap { $0 as? String }
        if names.count != stored.count {
            logger.error("The hidden place kinds held something other than names; ignoring it.")
        }
        return Set(names.compactMap(TrailPlaceSymbol.named))
    }
}
