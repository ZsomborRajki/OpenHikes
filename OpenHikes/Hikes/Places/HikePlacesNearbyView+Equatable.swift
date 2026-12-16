//
//  HikePlacesNearbyView+Equatable.swift
//  OpenHikes
//
//  When a pass of the sheet's navigation stack may rebuild *Places Nearby*.
//
//  `MapSheet` builds every pushed screen in one closure that reads the
//  sheet's path, so every push and pop over this screen, and every pass of
//  the sheet itself — a move between detents is one — hands it a new copy
//  of itself. Five of its inputs are closures, which SwiftUI cannot compare,
//  so every copy re-ran this body (#1706): the found places filtered again,
//  every place measured from the hiker and sorted, and every row of the list
//  built again under it. The pop that takes the screen away was one of them.
//
//  The shape `HikeDetailView+Equatable.swift` argues, and the closures are
//  left out for the reason it gives. `line` and `position` read the one
//  recorder the model was built with, and the other three append to the
//  sheet's path or call a method on its presentation, so everything each one
//  reaches outlives any one copy of it, and an older closure does exactly
//  what a newer one would. Everything else is the same instance on every
//  pass, compared by identity; its contents changing is something this body
//  observes directly.
//

import SwiftUI

extension HikePlacesNearbyView: Equatable {
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.hike === rhs.hike
            && lhs.around === rhs.around
            && lhs.mapController === rhs.mapController
            && lhs.placePins === rhs.placePins
            && lhs.photoPins === rhs.photoPins
            && lhs.session === rhs.session
    }
}
