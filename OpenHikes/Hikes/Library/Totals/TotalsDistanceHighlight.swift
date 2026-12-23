//
//  TotalsDistanceHighlight.swift
//  OpenHikes
//
//  Whether this year, so far, is ahead of last year as far as last year had got
//  by this day. Never against the whole of last year: a year of hiking is a
//  sum, and one in March against a whole year says only that it is March. A
//  value, so that the claim is asserted without a screen.
//

import Foundation
import RealModule

nonisolated struct TotalsDistanceHighlight: Equatable, Sendable {
    enum Standing: Equatable, Sendable {
        case ahead
        case behind
        case level
    }

    /// How near the shorter year has to come to the longer before the two are
    /// called level, as a share of the longer. A hike more or less in several
    /// hundred kilometres is not a year ahead or behind.
    static let levelTolerance = 0.05

    let standing: Standing
    /// This year so far.
    let thisYearMeters: Double
    /// Last year by this day.
    let lastYearMeters: Double

    /// `nil` with nothing to compare: no last year, or a day by which neither
    /// year has a hike in it.
    init?(totals: LibraryTotals) {
        guard totals.hasLastYear else { return nil }
        let now = totals.thisYear.distanceMeters
        let then = totals.lastYearByNow.distanceMeters
        let longer = max(now, then)
        guard longer > 0 else { return nil }
        thisYearMeters = now
        lastYearMeters = then
        if now.isApproximatelyEqual(to: then, relativeTolerance: Self.levelTolerance) {
            standing = .level
        } else {
            standing = now > then ? .ahead : .behind
        }
    }

    /// How long each year's bar is, as a share of the longer one's.
    var thisYearShare: Double { thisYearMeters / max(thisYearMeters, lastYearMeters) }
    var lastYearShare: Double { lastYearMeters / max(thisYearMeters, lastYearMeters) }
}
