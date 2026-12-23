//
//  TrailStopReordering.swift
//  OpenHikes
//
//  The drag that reorders the maker's route: iOS 27's `reorderable()` on the
//  rows' `ForEach` with `reorderContainer(for:)` on the list around it, and
//  `onMove` below 27.
//
//  What the iOS 27 pair needs, measured in a prototype on iOS 27.0:
//
//  - **One `ForEach`, alone among the section's dynamic rows.** A second one,
//    even empty, put a row dragged one place up at the end of the list and
//    ignored one dragged down. So the open fields are rows of the same
//    `ForEach`.
//  - **No conditional rows.** A `ForEach` whose closure builds its row inside
//    an `if` moves the row on screen and never calls the container.
//  - **Row modifiers after `reorderable()`**, or `listRowInsets` and
//    `listRowSeparator` are dropped.
//  - **Every drop changes the data.** Nothing stops a row being lifted, and
//    an ignored drop leaves it drawn where the finger left it. So the open
//    fields drag too, and are named by where they land.
//
//  Each branch is a `return` and not a view builder's `if`, which would wrap
//  the rows in another type than the one measured.
//

import SwiftUI

extension DynamicViewContent {
    /// Lets a press and hold lift one of these rows and drop it among the
    /// others. On iOS 27 the drop reaches
    /// ``SwiftUI/View/trailStopReorderContainer(_:)``; below it, `move`.
    ///
    /// - Parameter ids: the rows' identifiers in the order the list draws them,
    ///   which is what `onMove`'s offsets count.
    /// - Parameter move: the dragged rows' identifiers, and the row they now
    ///   sit in front of, or `nil` for the end.
    func trailStopsReorderable(
        _ ids: [String],
        move: @escaping (_ sources: [String], _ before: String?) -> Void
    ) -> some View {
        #if compiler(>=6.4)
        if #available(iOS 27.0, *) {
            return reorderable()
        } else {
            return movable(ids, move: move)
        }
        #else
        return movable(ids, move: move)
        #endif
    }

    private func movable(
        _ ids: [String],
        move: @escaping (_ sources: [String], _ before: String?) -> Void
    ) -> some DynamicViewContent {
        onMove { offsets, destination in
            let drop = TrailStopSlot.drop(in: ids, moving: offsets, to: destination)
            move(drop.sources, drop.before)
        }
    }
}

extension View {
    /// Where a drop among the stops is handed over on iOS 27, in the terms
    /// ``SwiftUI/DynamicViewContent/trailStopsReorderable(_:move:)`` gives
    /// `move`. Below 27 the rows report it themselves.
    func trailStopReorderContainer(_ move: @escaping (_ sources: [String], _ before: String?) -> Void) -> some View {
        #if compiler(>=6.4)
        if #available(iOS 27.0, *) {
            return reorderContainer(for: TrailStopSlot.self) { difference in
                switch difference.destination.position {
                case .before(let id): move(difference.sources, id)
                case .end: move(difference.sources, nil)
                }
            }
        } else {
            return self
        }
        #else
        return self
        #endif
    }
}
