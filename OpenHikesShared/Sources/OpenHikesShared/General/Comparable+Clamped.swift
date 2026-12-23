//
//  Comparable+Clamped.swift
//  OpenHikesShared
//
//  One spelling of "this value, held to that range", for the app, the widget
//  and the watch. Written by hand, because this library links no packages
//  (*Layout and targets* in AGENTS.md).
//
//  `min(max(x, 0), 1)` passes NaN through. This answers the lower bound, so
//  that a progress bar never gets a frame of NaN width.
//
//  A `ClosedRange` traps when its upper bound is below its lower, NaN
//  included, so a computed upper bound has to be shown never to fall below the
//  lower one at its site.
//

public extension Comparable {
    /// This value held to `range`. One that compares as neither below nor
    /// above it, a floating-point NaN, comes back as the lower bound.
    func clamped(to range: ClosedRange<Self>) -> Self {
        if self > range.upperBound { return range.upperBound }
        if self >= range.lowerBound { return self }
        return range.lowerBound
    }
}
