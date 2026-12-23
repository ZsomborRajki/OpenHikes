//
//  CommunityBrowser+HandOrder.swift
//  OpenHikes
//
//  The order the hiker dragged community rows into, applied to a section.
//

import Foundation

extension CommunityBrowser {
    /// `listings` with the hand-ordered rows first, in the order they were put.
    ///
    /// The rest keep the place the search gave them, which relies on
    /// `sorted(by:)` being stable: they all sort as `Int.max`.
    func arranged(_ listings: [CommunityListing]) -> [CommunityListing] {
        guard !handOrder.isEmpty else { return listings }
        return listings.sorted { first, second in
            (handOrder[first.id] ?? Int.max) < (handOrder[second.id] ?? Int.max)
        }
    }
}
