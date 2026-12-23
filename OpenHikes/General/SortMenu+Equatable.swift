//
//  SortMenu+Equatable.swift
//  OpenHikes
//
//  When a pass of the list the capsule stands over may rebuild it. The capsule
//  is handed the order as a `Binding`, which is new on every pass of the body
//  that makes it and is a dynamic property, so without `.equatable()` every
//  pass of the list would re-run this body to draw the same capsule.
//
//  The binding is compared by what it reads, the order in force, and is
//  otherwise left out, because an older one writes to the same place: the
//  hikes list's to `StoredSettings` and through its `@State` and `@Query`,
//  which an earlier copy of the list reads as it is now
//  (`QueryEarlierCopyTests`), and *Offline Maps*' to its
//  ``OfflineCountriesListState``. What else each captures from its pass,
//  ``title`` and ``value`` say. A new capture has to be compared here too.
//

import SwiftUI

extension SortMenu: Equatable {
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.selection == rhs.selection
            && lhs.title == rhs.title
            && lhs.value == rhs.value
            && lhs.identifier == rhs.identifier
            && lhs.label == rhs.label
            && lhs.options == rhs.options
    }
}
