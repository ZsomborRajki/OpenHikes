//
//  Hike+TrailBreakdowns.swift
//  OpenHikes
//
//  How a measured surface or difficulty breakdown is stored on a hike, how it
//  is read back out of it, and when opening the hike measures one.
//
//  Both are kept as metres per category rather than as percentages, so a
//  breakdown restored from the store recomputes its fractions the same way a
//  freshly measured one does.
//

import Foundation
import OpenHikesData

extension Hike {
    /// The stored breakdown, kept in ``surfaceMetersByCategory``.
    var surfaceBreakdown: TrailSurfaceBreakdown? {
        get { TrailSurfaceBreakdown(stored: surfaceMetersByCategory) }
        set { surfaceMetersByCategory = newValue?.stored ?? [:] }
    }

    /// The stored breakdown, kept in ``difficultyMetersByGrade``.
    var difficultyBreakdown: TrailDifficultyBreakdown? {
        get { TrailDifficultyBreakdown(stored: difficultyMetersByGrade) }
        set { difficultyMetersByGrade = newValue?.stored ?? [:] }
    }

    /// Whether opening this hike should measure its surface and difficulty:
    /// true while either breakdown reads as never analyzed, which includes a
    /// store holding only categories this build doesn't recognize.
    ///
    /// Once both are stored they are kept, even if the analyzer that measured
    /// them has changed since. ``Hike/surfaceMetersByCategory`` says why.
    var needsTrailBreakdowns: Bool {
        surfaceBreakdown == nil || difficultyBreakdown == nil
    }
}

nonisolated extension TrailBreakdown where Category: RawRepresentable, Category.RawValue == String {
    /// Rebuilds a breakdown from its ``stored`` form, or `nil` when that holds
    /// no metres of any category this build recognizes.
    ///
    /// Categories it does not recognize are dropped rather than refused, so a
    /// store written by a later version that adds one still opens, and the
    /// percentages renormalize over what is left.
    init?(stored: [String: Double]) {
        self.init(metersByCategory: Dictionary(uniqueKeysWithValues: stored.compactMap { name, meters in
            Category(rawValue: name).map { ($0, meters) }
        }))
        if isEmpty { return nil }
    }

    /// Metres by category name, as a hike keeps them on disk and in iCloud:
    /// the names and figures are a storage contract.
    var stored: [String: Double] {
        Dictionary(uniqueKeysWithValues: shares.map { ($0.category.rawValue, $0.meters) })
    }
}
