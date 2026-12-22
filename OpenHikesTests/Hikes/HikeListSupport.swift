//
//  HikeListSupport.swift
//  OpenHikesTests
//
//  What the suites about the library's order ask in one call and the app in
//  two, because it does something between them.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData

extension HikeListMetrics {
    /// Measures `hikeIDs` and publishes what was found, with none of the
    /// looks at history the list's task takes in between. Answers whether
    /// anything was written.
    @MainActor
    static func fillElevation(for hikeIDs: [UUID], in container: ModelContainer) async -> Bool {
        let measurements = await measureElevation(for: hikeIDs, in: container)
        return cacheElevation(measurements.figures, in: container)
    }
}

extension HikeListOrder {
    /// The order to draw, from positions read for this call. The app reads
    /// them once a pass and hands them on.
    static func arrangeAsStored(
        _ hikes: [Hike],
        activeHikeID: UUID?,
        sort: HikeListSort = .newest
    ) -> [Hike] {
        arrange(hikes, activeHikeID: activeHikeID, sort: sort, positions: positions(of: hikes))
    }
}
