//
//  TrailPlaceOneOfEach.swift
//  OpenHikes
//
//  One of each OpenStreetMap element in a list of places, for the searches
//  whose answers overlap.
//

import Algorithms
import Foundation
import OpenHikesData

/// What makes two places in a search's answer the same one.
nonisolated enum TrailPlaceSearchKey: Hashable, Sendable {
    /// The same element, whatever facts it carries.
    case element(TrailPlaceOSM.Element)
    /// A place the hiker made is a copy of nothing. Under a shared `nil`, only
    /// the first of them would be kept.
    case own(UUID)

    init(_ place: TrailPlace) {
        self = place.osm.map { .element($0.element) } ?? .own(place.id)
    }
}

extension Sequence<TrailPlace> {
    /// The first place of each element, in the order given, and every place
    /// that has none.
    nonisolated func oneOfEachElement() -> [TrailPlace] {
        uniqued(on: TrailPlaceSearchKey.init)
    }
}
