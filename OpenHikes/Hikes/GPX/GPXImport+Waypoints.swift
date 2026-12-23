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
    /// Whether a `<wpt>` is one of our photographs.
    ///
    /// The symbol decides first, because a hiker may call a spring *Photo*,
    /// which ``GPXExport`` writes as that name beside `<sym>Water</sym>`. The
    /// name decides only beside a time: a reader that drops or swaps our symbol
    /// keeps the name and the time, and no place this app writes has a `<time>`
    /// (``GPXExport/appendPlaces(_:to:)``).
    static func isPhotograph(
        symbol: String?,
        name: String?,
        isTimed: Bool,
        photographName: String = GPXExport.photographName
    ) -> Bool {
        if let symbol {
            if isPhotographLabel(symbol, photographName: photographName) { return true }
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
