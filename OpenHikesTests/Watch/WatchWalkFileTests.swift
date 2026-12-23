//
//  WatchWalkFileTests.swift
//  OpenHikesTests
//
//  A walk arriving through `WCSession`'s own delegate methods, by either of the
//  two ways a watch sends one. The Simulator carries no transfers, so this is
//  as close as a suite gets.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import OpenHikesShared
import SwiftData
import Testing
import WatchConnectivity

@MainActor
@Suite("A walk sent by the watch")
struct WatchWalkFileTests {
    private typealias Fixture = WatchWalkImportTests.Fixture

    /// Through the protocol, as the framework calls it: where the delegate has
    /// no method for a file, the framework throws the file away and tells the
    /// watch it was delivered.
    @Test("a walk of any length arrives as the file the watch queued")
    func aFileBecomesAHike() async throws {
        let walk = Fixture.walk(fixCount: 12_000)
        let directory = FileManager.default.temporaryDirectory.appending(path: "watch-walk-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let queue = WatchWalkQueue(directory: directory)
        _ = await queue.enqueue(walk)
        let file = try #require(await queue.file(of: walk.sessionID))
        let container = try Fixture.modelContainer()
        let coordinator = WatchSessionCoordinator(container: container, defaults: Scratch.defaults())

        let delegate: any WCSessionDelegate = coordinator
        delegate.session?(
            .default,
            didReceive: ArrivedFile(at: file, metadata: WatchLink.fileMetadata(ofWalk: walk.sessionID))
        )
        // As the system does once the delegate has returned.
        try FileManager.default.removeItem(at: file)

        try await expectHike(from: walk, in: container)
    }

    @Test("a walk an earlier watch build sent as a user info still arrives")
    func aUserInfoBecomesAHike() async throws {
        let walk = Fixture.walk()
        let container = try Fixture.modelContainer()
        let coordinator = WatchSessionCoordinator(container: container, defaults: Scratch.defaults())

        coordinator.session(.default, didReceiveUserInfo: [
            "kind": "recordedWalk",
            "session": walk.sessionID.uuidString,
            "body": try JSONEncoder().encode(walk),
        ])

        try await expectHike(from: walk, in: container)
    }

    private func expectHike(from walk: WatchRecordedWalk, in container: ModelContainer) async throws {
        await settleDelegateHop(until: "the walk is saved") {
            (try? Fixture.hikeCount(in: container)) == 1
        }
        let context = ModelContext(container)
        let hike = try #require(try context.fetch(FetchDescriptor<Hike>()).first)
        #expect(hike.watchSessionID == walk.sessionID)
        #expect(hike.route.count == walk.fixes.count)
    }

    /// `WCSession` alone makes a real one.
    nonisolated private final class ArrivedFile: WCSessionFile {
        private let url: URL
        private let carried: [String: Any]

        init(at url: URL, metadata: [String: Any]) {
            self.url = url
            carried = metadata
            super.init()
        }

        override var fileURL: URL { url }
        // swiftlint:disable:next discouraged_optional_collection
        override var metadata: [String: Any]? { carried }
    }
}
