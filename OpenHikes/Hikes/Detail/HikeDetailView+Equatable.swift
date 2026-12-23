//
//  HikeDetailView+Equatable.swift
//  OpenHikes
//
//  When a pass of the sheet's navigation stack may rebuild the hike's screen.
//
//  `MapSheet` builds every pushed screen in one closure that reads the sheet's
//  path, so each push, each pop and each pass of the sheet (a drag between
//  detents is one) hands this screen a new copy of itself. SwiftUI cannot
//  compare closures, so without this every copy re-runs the body and the whole
//  card.
//
//  - The callbacks are left out, as in `MapSheet` and `MapSheetHikes`: each one
//    reaches only storage that outlives any one copy, so an older closure does
//    what a newer one would. `prepareContent` is set only by a suite.
//  - The trail graph, the community transport, the hike links and the watch
//    link are left out: each is a `let` of the one `OpenHikesModel`, and some
//    are structs with no identity to compare.
//  - The rest are the same instances on every pass, compared by identity. This
//    body observes their contents, and the hike's, directly.
//

import SwiftUI

extension HikeDetailView: Equatable {
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.hike === rhs.hike
            && lhs.isSheetCompact == rhs.isSheetCompact
            && lhs.interaction === rhs.interaction
            && lhs.highlight === rhs.highlight
            && lhs.mapController === rhs.mapController
            && lhs.autoSave === rhs.autoSave
            && lhs.entitlement === rhs.entitlement
            && lhs.settings === rhs.settings
            && lhs.locationManager === rhs.locationManager
            && lhs.backgroundTracker === rhs.backgroundTracker
            && lhs.selectedLine === rhs.selectedLine
            && lhs.lineStoreWatch === rhs.lineStoreWatch
            && lhs.routeShading === rhs.routeShading
            && lhs.walkSession === rhs.walkSession
            && lhs.photoCapture === rhs.photoCapture
            && lhs.photoPins === rhs.photoPins
            && lhs.placePins === rhs.placePins
    }
}
