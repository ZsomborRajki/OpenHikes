//
//  OverpassRetryDeadline.swift
//  OpenHikes
//
//  How long Overpass has asked this app to leave it alone.
//
//  A launch asks Overpass from four places: two trail graph providers (one
//  that asks the pre-built squares first, and the trail maker's, which routes
//  over roads no square holds, see `OpenHikesModel.makeTrailGraphProviders(retryDeadline:)`),
//  the Community search (`CuratedTrailSource`) and the place search
//  (`TrailPointSource`). Overpass sees one address behind all of them. A `429`
//  any of them earns has to stop the others too, or *Search this area* asked
//  a moment after a refused Community search asks again at once, doubling the
//  requests against a volunteer-run API. So the deadline is nobody's own: it
//  is one of these, which the launch makes once and hands all four
//  (`OpenHikesModel.makeDependencies(container:defaults:)`).
//

import Foundation
import Synchronization

/// The moment until which Overpass asked not to be asked, shared by
/// everything a launch asks it through.
///
/// A `final class` behind a `Mutex` rather than an actor, because it is read
/// and written from inside its callers' own actors and from the providers'
/// fetches, which run outside theirs, where a hop would be a suspension for
/// four lines.
nonisolated final class OverpassRetryDeadline: Sendable {
    private let until = Mutex<Date?>(nil)

    /// How long is left to wait at `now`, or `nil` when Overpass may be
    /// asked.
    func delay(at now: Date) -> TimeInterval? {
        until.withLock { until in
            guard let until, until > now else { return nil }
            return until.timeIntervalSince(now)
        }
    }

    /// Overpass asked for `delay` seconds from `now`: kept unless an earlier
    /// refusal asked for longer.
    ///
    /// Called only for a `429` Overpass itself sent. A caller refused here,
    /// before it asked, passes on what ``delay(at:)`` said and records
    /// nothing, because recording that again at a later clock reading would
    /// push the deadline back by however long the refusal took to reach it.
    ///
    /// - Returns: How long is left to wait at `now`, which is longer than
    ///   `delay` when an earlier refusal asked for longer. That, not `delay`,
    ///   is what a caller reports, so a hiker told to wait that long is not
    ///   refused again when they ask.
    @discardableResult func refuse(for delay: TimeInterval, at now: Date) -> TimeInterval {
        until.withLock { until in
            let held = max(until ?? .distantPast, now.addingTimeInterval(delay))
            until = held
            return held.timeIntervalSince(now)
        }
    }
}
