//
//  OfflineCountrySort.swift
//  OpenHikes
//
//  The orders *Offline Maps* can be put in. What each does to the list is
//  ``OfflineCountryDirectory``'s.
//
//  *Nearest* is the order the list opens in wherever the hiker's position is
//  known, because the area a hiker wants is nearly always the one they are in
//  or next to. The choice lasts as long as the list is up.
//

import Foundation

enum OfflineCountrySort: Hashable {
    case largest
    case name
    case nearest

    /// The orders to offer, the one the list opens in first.
    static func offered(hasPosition: Bool) -> [Self] {
        hasPosition ? [.nearest, .name, .largest] : [.name, .largest]
    }

    /// The hiker's choice where it is offered, and otherwise the order the list
    /// opens in.
    static func inForce(chosen: Self?, hasPosition: Bool) -> Self {
        if let chosen, chosen != .nearest || hasPosition { return chosen }
        return hasPosition ? .nearest : .name
    }

    /// Phrased as the answer rather than the field, as the hikes list's are.
    var title: String {
        switch self {
        case .nearest: String(localized: "Nearest")
        case .name: String(localized: "Name")
        case .largest: String(localized: "Largest")
        }
    }

    var symbol: String {
        switch self {
        case .nearest: "location"
        case .name: "textformat.abc"
        case .largest: "internaldrive"
        }
    }
}
