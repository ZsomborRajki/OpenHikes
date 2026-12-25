//
//  HikePlacesNearbyView+Equatable.swift
//  OpenHikes
//
//  When a pass of the sheet's navigation stack may rebuild *Places Nearby*. The
//  closures are left out of the comparison, or every push, pop and move between
//  detents would filter, measure, sort and draw the whole list again.
//
//  Leaving them out is safe: `line`, `position` and `hasFix` read the one
//  recorder the model was built with, and the other three only reach the
//  sheet's path and its presentation, so an older closure does exactly what a
//  newer one would.
//  The rest is compared by identity, and this body observes its contents
//  directly.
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
