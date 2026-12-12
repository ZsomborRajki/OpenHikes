//
//  GPXImport+Waypoints.swift
//  OpenHikes
//
//  What a `<wpt>` says it is: one of our photographs, or a marked place, and
//  which of the eight a place claims. Split from the parser for length.
//

import Foundation
import OpenHikesData

nonisolated extension GPXImport {
    /// Whether a `<wpt>` with this `<sym>` and `<name>`, carrying a `<time>`
    /// or not, is one of our photographs.
    ///
    /// **The symbol decides first, because it is the file saying what the
    /// waypoint is.** *Photo* there is a photograph, and one of the eight a
    /// place can claim is a place, whatever it is called. A hiker may call a
    /// spring *Photo*, and ``GPXExport`` writes it as that name beside
    /// `<sym>Water</sym>`: read by its name, it was taken for a photograph,
    /// then dropped for the capture time a place never carries, and the
    /// spring and its note were lost on the way back in (#1988).
    ///
    /// **The name decides only beside a time.** A reader that drops a symbol
    /// it has no glyph for, or swaps ours for one of its own, keeps the label
    /// and the time, and that photograph must not lose the round trip. But a
    /// name is a word anyone may give a place, and only a photograph carries
    /// a `<time>`: no place this app writes does
    /// (``GPXExport/appendPlaces(_:to:)``). So a waypoint called *Photo* with
    /// no time is far likelier the place our exporter writes than one of our
    /// photographs that another reader stripped of both its symbol and its
    /// time, which could not be kept without its time anyway.
    ///
    /// `photographName` is this device's word for one, the name ``GPXExport``
    /// writes. A parameter so a suite can ask about every language's word.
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

    /// A `<sym>` read as one of the eight, case-insensitively.
    ///
    /// Case-insensitive because a symbol name is a lookup key in somebody
    /// else's table rather than text this app wrote — the same reason
    /// ``isPhotographLabel(_:photographName:)`` is.
    static func symbol(named raw: String) -> TrailPlaceSymbol? {
        TrailPlaceSymbol.allCases.first { candidate in
            candidate.rawValue.caseInsensitiveCompare(raw) == .orderedSame
        }
    }

    /// Whether one `<sym>` or `<name>` is a label ``GPXExport`` writes: the
    /// symbol, or `photographName`, the device's word for a photograph.
    ///
    /// Case-insensitive, because a symbol name is a lookup key in somebody
    /// else's table rather than text this app wrote.
    private static func isPhotographLabel(_ label: String, photographName: String) -> Bool {
        label.caseInsensitiveCompare(GPXExport.photographSymbol) == .orderedSame
            || label.caseInsensitiveCompare(photographName) == .orderedSame
    }
}
