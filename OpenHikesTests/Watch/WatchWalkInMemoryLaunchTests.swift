//
//  WatchWalkInMemoryLaunchTests.swift
//  OpenHikesTests
//
//  A walk from the watch arriving on a launch whose store is the in-memory
//  fallback. Imported there, it was saved where it is gone when the app
//  quits, and the receipt that followed had the watch delete the only copy.
//  Refused, no receipt goes, so the watch keeps the walk and offers it again
//  at the next launch.
//

import Foundation
@testable import OpenHikes
import OpenHikesShared
import SwiftData
import Testing

@MainActor
@Suite("A walk from the watch on an in-memory launch")
struct WatchWalkInMemoryLaunchTests {
    private typealias Fixture = WatchWalkImportTests.Fixture

    private static func defaults() throws -> UserDefaults {
        try #require(UserDefaults(suiteName: "watch-walk-in-memory-\(UUID().uuidString)"))
    }

    @Test("an in-memory launch takes no walk, so no receipt has the watch delete it")
    func inMemoryLaunchLeavesTheWalkOnTheWatch() async throws {
        let walk = Fixture.walk()
        let fallback = try Fixture.modelContainer()
        let inMemory = WatchSessionCoordinator(
            container: fallback,
            defaults: try Self.defaults(),
            storageIsDurable: false
        )
        let durableStore = try Fixture.modelContainer()
        let durable = WatchSessionCoordinator(container: durableStore, defaults: try Self.defaults())

        #expect(!inMemory.keep(walk), "refused: the import and its receipt never start")
        #expect(durable.keep(walk))

        await settleDelegateHop(until: "the durable launch has saved the walk") {
            (try? Fixture.hikeCount(in: durableStore)) == 1
        }
        #expect(try Fixture.hikeCount(in: fallback) == 0)
    }
}
