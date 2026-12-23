//
//  Hike+TrailBreakdowns.swift
//  OpenHikes
//
//  How a measured surface or difficulty breakdown is stored on a hike, in
//  metres per category, so that one read back works out its fractions as a
//  freshly measured one does.
//

import Foundation
import OpenHikesData

extension Hike {
    var surfaceBreakdown: TrailSurfaceBreakdown? {
        get { TrailSurfaceBreakdown(stored: surfaceMetersByCategory) }
        set { surfaceMetersByCategory = newValue?.stored ?? [:] }
    }

    var difficultyBreakdown: TrailDifficultyBreakdown? {
        get { TrailDifficultyBreakdown(stored: difficultyMetersByGrade) }
        set { difficultyMetersByGrade = newValue?.stored ?? [:] }
    }

    /// True while either breakdown reads as never analyzed, which includes one
    /// holding only categories this build does not know.
    /// ``Hike/surfaceMetersByCategory`` says why a stored one is kept.
    var needsTrailBreakdowns: Bool {
        surfaceBreakdown == nil || difficultyBreakdown == nil
    }
}

nonisolated extension TrailBreakdown where Category: RawRepresentable, Category.RawValue == String {
    /// `nil` when `stored` holds no category this build knows. An unknown one
    /// is dropped, so that a store a later version wrote still opens.
    init?(stored: [String: Double]) {
        self.init(metersByCategory: Dictionary(uniqueKeysWithValues: stored.compactMap { name, meters in
            Category(rawValue: name).map { ($0, meters) }
        }))
        if isEmpty { return nil }
    }

    /// Metres by category name. The names and figures are a storage contract.
    var stored: [String: Double] {
        Dictionary(uniqueKeysWithValues: shares.map { ($0.category.rawValue, $0.meters) })
    }
}
