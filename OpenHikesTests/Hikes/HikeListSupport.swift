//
//  HikeListSupport.swift
//  OpenHikesTests
//
//  What the suites about the library's order ask in one call and the app in
//  more, because it does something between them.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData

extension HikeListMetrics {
    /// Reads `hikeIDs`' lines and writes what they climb, as a pass of the
    /// library's does. Answers whether anything was written.
    @MainActor
    static func fillElevation(for hikeIDs: [UUID], in container: ModelContainer) async throws -> Bool {
        let found = await relief(of: hikeIDs, in: container)
        return try cacheElevation(await changed(among: found, in: container), in: container)
    }

    static func relief(of hikeIDs: [UUID], in container: ModelContainer) async -> [UUID: Relief] {
        await LibraryLines.readLines(hikeIDs, in: container).compactMapValues { read in
            guard case let .line(_, _, relief) = read else { return nil }
            return relief
        }
    }
}

extension Hike {
    /// The figures the list is sorted by. The app reads and writes them only
    /// on the sidecars it has fetched.
    var climbMeters: Double? {
        get { localState?.climbMeters }
        set { writtenState?.climbMeters = newValue }
    }

    var descentMeters: Double? {
        get { localState?.descentMeters }
        set { writtenState?.descentMeters = newValue }
    }

    private var writtenState: HikeLocalState? {
        modelContext.flatMap { try? HikeLocalState.forHike(id, in: $0) }
    }
}

extension HikeListOrder {
    /// Whether the hiker has taken over the order.
    static func isCustom(_ hikes: [Hike]) -> Bool {
        !positions(of: hikes).isEmpty
    }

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
