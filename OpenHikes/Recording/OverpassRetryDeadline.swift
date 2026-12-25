//
//  OverpassRetryDeadline.swift
//  OpenHikes
//
//  How long Overpass has asked this app to leave it alone.
//
//  The two trail graph providers, the Community search and the place search
//  all ask from one address, so a `429` any of them earns has to stop the
//  others too. The launch makes one of these and hands it to all four
//  (`OpenHikesModel.makeDependencies(container:defaults:storageIsDurable:)`).

import Foundation
import Synchronization

/// The moment until which Overpass asked not to be asked. A `Mutex` and not an
/// actor, because its callers are on actors of their own or on none.
nonisolated final class OverpassRetryDeadline: Sendable {
    private let until = Mutex<Date?>(nil)

    /// How long is left to wait at `now`, or `nil` when Overpass may be asked.
    func delay(at now: Date) -> TimeInterval? {
        until.withLock { until in
            guard let until, until > now else { return nil }
            return until.timeIntervalSince(now)
        }
    }

    /// Overpass asked for `delay` seconds from `now`: kept unless an earlier
    /// refusal asked for longer.
    ///
    /// Called only for a `429` Overpass itself sent. A caller refused by
    /// ``delay(at:)`` records nothing, because recording that again would push
    /// the deadline back by however long the refusal took to reach it.
    ///
    /// - Returns: How long is left to wait, which can be longer than `delay`,
    ///   and is what a caller reports.
    @discardableResult func refuse(for delay: TimeInterval, at now: Date) -> TimeInterval {
        until.withLock { until in
            let held = max(until ?? .distantPast, now.addingTimeInterval(delay))
            until = held
            return held.timeIntervalSince(now)
        }
    }
}
