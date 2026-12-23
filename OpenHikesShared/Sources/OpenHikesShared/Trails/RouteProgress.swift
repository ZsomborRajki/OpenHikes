//
//  RouteProgress.swift
//  OpenHikesShared
//
//  How far along a route a position is, as a fraction of the whole, and how
//  far is left. Written once, so that the widget, the Live Activity, the
//  watch and the app cannot read one position as two percentages.
//

import Foundation

public enum RouteProgress {
    /// Clamped to 0…1, and `nil` for a route with no length.
    public static func fraction(along distance: Double, of total: Double) -> Double? {
        guard total > 0 else { return nil }
        return (distance / total).clamped(to: 0...1)
    }

    /// Never below zero.
    public static func remaining(along distance: Double, of total: Double) -> Double {
        max(0, total - distance)
    }
}
