//
//  CommunityListing+Presentation.swift
//  OpenHikes
//
//  The color a shared hike is drawn in, everywhere it is drawn. Apart from
//  ``CommunityListing``, because the payload types stay clear of SwiftUI.
//

import SwiftUI

nonisolated extension CommunityListing {
    /// This listing's own color: its row's tile, its pin, its line and its
    /// chart. One color for all listings would leave nothing on a map full of
    /// trails to say which one a row is about.
    ///
    /// Worked out from ``CommunityListing/id``, because every search fetches a
    /// listing afresh and its color must not change with it. The same id is
    /// kept in ``Hike/importedFromListingID``, and an import keeps this color.
    /// See ``CommunityImport``.
    var tint: Color { RouteTint.stable(for: id) }

    /// The same color in the form ``Hike/tintHex`` stores. Here, so that
    /// ``CommunityImport`` stays clear of SwiftUI.
    var tintHex: String { tint.hexRGBA }
}
