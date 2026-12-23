//
//  TrailPlace+Label.swift
//  OpenHikes
//
//  What a place and its kind are called on screen. In the app and not in
//  `OpenHikesData`, because only an app target's build extracts strings into a
//  catalog.
//

import Foundation
import OpenHikesData

nonisolated extension TrailPlaceSymbol {
    /// The word shown for a kind. Never ``rawValue``, even where the two read
    /// the same: that is what stored rows and exported files hold.
    var label: String {
        switch self {
        case .viewpoint: String(localized: "Viewpoint")
        case .water: String(localized: "Water")
        case .shelter: String(localized: "Shelter")
        case .junction: String(localized: "Junction")
        case .parking: String(localized: "Parking")
        case .summit: String(localized: "Summit")
        case .camp: String(localized: "Camp")
        case .caution: String(localized: "Caution")
        }
    }
}

nonisolated extension TrailPlace {
    /// What this place is called on screen: its name, or the word for what it
    /// is, or simply *Place*. Having no name is the normal case.
    var displayName: String {
        if !name.isEmpty { return name }
        return Self.unnamedName(for: symbol)
    }

    /// What a place of `kind` is called when nobody has named it. Every form
    /// that edits a place shows it as the empty name field's prompt, so the two
    /// must stay one rule.
    static func unnamedName(for kind: TrailPlaceSymbol?) -> String {
        kind?.label ?? String(localized: "Place")
    }
}
