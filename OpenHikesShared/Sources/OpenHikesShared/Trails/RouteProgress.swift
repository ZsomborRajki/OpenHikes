//
//  RouteProgress.swift
//  OpenHikesShared
//
//  How far along a route a position is, as a fraction of the whole, and how
//  far is left: the arithmetic behind every progress readout, written once.
//
//  Four surfaces turn a distance along a route into a percentage and a
//  distance left: the widget (`SharedTrailSnapshot`), the Live Activity
//  (`HikeActivityAttributes`), the watch (`WatchRouteTracker`) and the app
//  (`RouteProfile`, in OpenHikesData, which depends on this package). Each
//  calls here, so one position cannot read as two percentages. A route of no
//  length has no fraction, because a percentage of nothing means nothing; a
//  surface that must draw a figure all the same, as the watch does, says so
//  at its call with `?? 0`.
//
//  Hand-written rather than borrowed, because the shared library takes no
//  package dependency (*Layout and targets* in AGENTS.md).
//

import Foundation

/// The fraction of a route walked, and the distance left, from a distance
/// along it.
public enum RouteProgress {
    /// How far along a route of `total` metres a position `distance` metres
    /// along it is, clamped to 0…1. `nil` for a route with no length.
    public static func fraction(along distance: Double, of total: Double) -> Double? {
        guard total > 0 else { return nil }
        return (distance / total).clamped(to: 0...1)
    }

    /// Metres still to walk from `distance` metres along a route of `total`
    /// metres, never below zero.
    public static func remaining(along distance: Double, of total: Double) -> Double {
        max(0, total - distance)
    }
}
