//
//  HikePlacesNearbySession.swift
//  OpenHikes
//
//  What *Places Nearby* has found and asked. ``SheetPresentation`` keeps it
//  while the screen is on the stack, because a turn of the phone builds the
//  screen again.
//

import CoreLocation
import Observation

@Observable
final class HikePlacesNearbySession: SheetSession {
    let search = HikePlacesAroundSearch()
    /// What the rows are measured from: the hiker as the screen opened, or the
    /// middle of the first search where there was no fix.
    var origin: CLLocationCoordinate2D?
    var asked = PlacesNearbySearch()
    /// How often the hiker had moved the map (``TrailPlacesAround/hikerMoves``)
    /// as the screen opened with no walk and no fix to look around: the first
    /// fix does not move a map they have moved since. `nil` once anything has
    /// been asked about.
    var movesBeforeFix: Int?

    /// Nothing: ``search`` never asks here. The map's finder does, and the
    /// screen withdraws that as it lets the map go.
    func end() { /* intentionally empty */ }
}
