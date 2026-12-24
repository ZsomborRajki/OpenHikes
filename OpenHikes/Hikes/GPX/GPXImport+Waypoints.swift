//
//  GPXImport+Waypoints.swift
//  OpenHikes
//
//  What a `<wpt>` says it is: one of our photographs, or a marked place, and
//  which symbol a place claims.
//

import Foundation
import OpenHikesData

nonisolated extension GPXImport {
    /// Whether a `<wpt>` is one of our photographs. This app writes a `<time>`
    /// on every one, and on no place (``GPXExport/appendPlaces(_:to:)``), so a
    /// waypoint with none is a place, whatever it is called.
    ///
    /// The symbol decides first, because a hiker may call a spring *Photo*,
    /// which ``GPXExport`` writes as that name beside `<sym>Water</sym>`. The
    /// name is for a reader that drops or swaps our symbol and keeps the rest.
    ///
    /// - Parameter hasUnusableTime: The file gives a time, and ``TimeReader``
    ///   refused it. Beside our symbol that is still a photograph, which is
    ///   left out: a Commons copy can be older than ``PlausibleTimestamp``
    ///   goes, and would come back as a place called *Photo*.
    static func isPhotograph(
        symbol: String?,
        name: String?,
        isTimed: Bool,
        hasUnusableTime: Bool = false,
        photographName: String = GPXExport.photographName
    ) -> Bool {
        if let symbol {
            if isPhotographLabel(symbol, photographName: photographName) { return isTimed || hasUnusableTime }
            if Self.symbol(named: symbol) != nil { return false }
        }
        guard isTimed, let name else { return false }
        return isPhotographLabel(name, photographName: photographName)
    }

    /// Case-insensitive, here and below, because a symbol name is a lookup key
    /// in somebody else's table.
    static func symbol(named raw: String) -> TrailPlaceSymbol? {
        TrailPlaceSymbol.allCases.first { candidate in
            candidate.rawValue.caseInsensitiveCompare(raw) == .orderedSame
        }
    }

    private static func isPhotographLabel(_ label: String, photographName: String) -> Bool {
        label.caseInsensitiveCompare(GPXExport.photographSymbol) == .orderedSame
            || label.caseInsensitiveCompare(photographName) == .orderedSame
    }
}
