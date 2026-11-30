//
//  Comparable+Clamped.swift
//  OpenHikesShared
//
//  One spelling of "this value, held to that range", for the app, the widget
//  and the watch alike. This library links no packages (*Layout and targets*
//  in AGENTS.md), so it is written by hand rather than taken from one.
//
//  Before it, each site clamped with `min` and `max`, typed two ways that
//  disagree on NaN: `min(max(x, 0), 1)` passed NaN through, while
//  `min(1, max(0, x))` returned 0. Here the answer is always in the range,
//  and NaN, which is neither below nor above it, comes back as the lower
//  bound. That is what every site wants: a progress bar draws nothing rather
//  than a frame of NaN width, and a position or a fraction stays a number
//  the code after it can read, rather than one every comparison is false
//  about.
//
//  A `ClosedRange` traps when its upper bound is below its lower, NaN
//  included, so a computed upper bound has to be shown never to fall below
//  the lower one at its site.
//

public extension Comparable {
    /// This value held to `range`: its lower bound when the value is below
    /// it, its upper bound when above, and the value itself otherwise. A
    /// value that compares as neither, a floating-point NaN, comes back as
    /// the lower bound, so the answer is always in the range.
    func clamped(to range: ClosedRange<Self>) -> Self {
        if self > range.upperBound { return range.upperBound }
        if self >= range.lowerBound { return self }
        return range.lowerBound
    }
}
