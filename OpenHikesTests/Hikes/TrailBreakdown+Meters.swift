//
//  TrailBreakdown+Meters.swift
//  OpenHikesTests
//

@testable import OpenHikes

nonisolated extension TrailBreakdown {
    /// The metres in one category, and none for one the route never touched.
    func meters(for category: Category) -> Double {
        shares.first { $0.category == category }?.meters ?? 0
    }
}
