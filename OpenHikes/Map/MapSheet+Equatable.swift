//
//  MapSheet+Equatable.swift
//  OpenHikes
//
//  When a pass of `OpenHikesView` is allowed to rebuild the sheet, whose body
//  is its `NavigationStack`. The root reads the selected hike, and SwiftData
//  notifies on every write to a `@Model`, equal or not. A write that landed in
//  the frame a push finished would give the stack a second update in it: see
//  *The map screen* in `AGENTS.md`.
//
//  The closures are left out for the reason ``MapSheetHikes`` gives. The rest
//  are the same instances on every pass, compared by identity, and this view's
//  own body observes their contents.
//

import SwiftUI

extension MapSheet: Equatable {
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.selectedHike === rhs.selectedHike
            && lhs.presentation === rhs.presentation
            && lhs.highlight === rhs.highlight
            && lhs.walkHighlight === rhs.walkHighlight
            && lhs.mapController === rhs.mapController
            && lhs.photoCapture === rhs.photoCapture
            && lhs.photoPins === rhs.photoPins
            && lhs.placePins === rhs.placePins
            && lhs.trailMaker === rhs.trailMaker
    }
}
