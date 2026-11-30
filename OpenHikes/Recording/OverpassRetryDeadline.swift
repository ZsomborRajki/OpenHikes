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
/// and written from inside the providers' own actors, where a hop would be a
/// suspension for four lines.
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
    func refuse(for delay: TimeInterval, at now: Date) {
        until.withLock { until in
            until = max(until ?? .distantPast, now.addingTimeInterval(delay))
        }
    }
}
