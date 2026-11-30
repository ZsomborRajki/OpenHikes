//
//  TrailPlaceOneOfEach.swift
//  OpenHikes
//
//  One of each OpenStreetMap element in a list of places, for the searches
//  whose answers overlap: neighbouring corridor stretches both answer for the
//  hut on their shared edge, and the squares kept on the device and the store
//  of earlier Overpass answers both hold the summit.
//
//  The element is ``TrailPlaceOSM/Element``, never the whole
//  ``TrailPlaceOSM``, whose `Hashable` counts the facts two answers may
//  disagree on. A place with no element — one the hiker made — is no copy of
//  anything, so it is kept under its own id rather than under a shared `nil`,
//  which would leave only the first of them.
//

import Algorithms
import Foundation
import OpenHikesData

/// What makes two places in a search's answer the same one.
nonisolated enum TrailPlaceSearchKey: Hashable, Sendable {
    /// A place from OpenStreetMap: the same element, whatever it carries.
    case element(TrailPlaceOSM.Element)
    /// A place the hiker made, which only it can be.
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
