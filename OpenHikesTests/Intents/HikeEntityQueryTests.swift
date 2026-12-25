//
//  HikeEntityQueryTests.swift
//  OpenHikesTests
//
//  Which name each hike is published under, and which hikes are published at all.
//
//  A name is matched here as Siri and the pickers match it, against the App Group's
//  catalogue through ``SharedHikeCatalog/hikes(matching:)``: a test of any other
//  matcher would pass whatever Siri did. How that match works is
//  `SharedHikeCatalogTests`'.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
@testable import OpenHikesShared
import SwiftData
import Testing

@Suite("Hike entity query")
final class HikeEntityQueryTests {
    private let container: ModelContainer
    private let context: ModelContext

    init() throws {
        container = try Fixture.modelContainer()
        context = ModelContext(container)
    }

    // MARK: - Naming a hike

    /// A renamed hike keeps its imported `title`.
    @Test("a renamed hike is found by the name the hiker gave it")
    func renamedHikesAreFoundByTheirNewName() async throws {
        try insert(title: "2026-07-04 14:12") { hike in
            hike.customName = "Kalvarienberg"
        }
        let catalog = try await publishedCatalog()

        #expect(catalog.hikes(matching: "Kalvarienberg").map(\.name) == ["Kalvarienberg"])
        #expect(
            catalog.hikes(matching: "2026-07-04").isEmpty,
            "the imported title is not a name anybody has seen"
        )
    }

    /// Asked of a blank query too, which is every published hike: the draft has to
    /// be missing from the catalogue, not merely fail to match.
    @Test("a recording in progress cannot be named")
    func aDraftIsNotNameable() async throws {
        try insert(title: "Being walked now") { hike in
            hike.isRecording = true
        }
        try insert(title: "Thumsee Loop")
        let catalog = try await publishedCatalog()

        #expect(catalog.hikes(matching: "walked").isEmpty)
        #expect(catalog.hikes(matching: "").map(\.name) == ["Thumsee Loop"])
    }

    // MARK: - Resolving an identifier

    @Test("a hike asked about by its identifier is the one reported")
    func anIdentifierFindsItsHike() throws {
        try insert(title: "First")
        let second = try insert(title: "Second")
        try insert(title: "Third")

        let found = try coordinator().finishedHike(withID: second)
        #expect(found.id == second)
        #expect(found.name == "Second")
    }

    /// Another hike is in the library, so an answer about an empty one would be
    /// wrong.
    @Test("asking about one hike that is gone says so")
    func oneMissingHikeIsReported() throws {
        try insert(title: "Still here")

        #expect(throws: HikeIntentFailure.hikeNotFound) {
            try coordinator().finishedHike(withID: UUID())
        }
    }

    @Test("asking about a recording in progress by its identifier finds no hike")
    func aDraftIsNotResolved() throws {
        let draft = try insert(title: "Being walked now") { hike in
            hike.isRecording = true
        }

        #expect(throws: HikeIntentFailure.hikeNotFound) {
            try coordinator().finishedHike(withID: draft)
        }
    }

    /// The draft is saved first, so that a fetch of either finds it first.
    @Test("a draft with a finished hike's identifier does not hide the hike")
    func aDraftDoesNotHideAFinishedHike() throws {
        let shared = UUID()
        try insert(title: "Being walked now") { hike in
            hike.id = shared
            hike.isRecording = true
        }
        try insert(title: "Thumsee Loop") { $0.id = shared }

        #expect(try coordinator().finishedHike(withID: shared).name == "Thumsee Loop")
    }

    @Test("a hike missing from the in-memory fallback is unread, not gone")
    func aMissingHikeOnTemporaryStorageIsNotGone() {
        #expect(throws: HikeIntentFailure.storage) {
            try coordinator(storageIsDurable: false).finishedHike(withID: UUID())
        }
    }

    // MARK: - What the entity carries

    @Test("the entity carries the name the hiker sees and a subtitle under it")
    func theEntityDescribesItself() async throws {
        try insert(title: "Thumsee Loop", distanceMeters: 8400)
        let hike = try #require(try await coordinator().finishedHikes().first)

        let entity = HikeEntity(hike)
        #expect(entity.name == "Thumsee Loop")
        #expect(entity.id == hike.id)
        #expect(entity.distance.value == 8400)
    }

    @Test("suggestions are the most recent hikes, newest first")
    func suggestionsAreRecentFirst() async throws {
        try insert(title: "Older", daysAgo: 3)
        try insert(title: "Newest", daysAgo: 1)
        try insert(title: "Middle", daysAgo: 2)

        let all = try await coordinator().finishedHikes()
        #expect(all.map(\.name) == ["Newest", "Middle", "Older"])
    }

    // MARK: - Harness

    private lazy var now = Date(timeIntervalSince1970: 1_757_000_000)

    private func publishedCatalog() async throws -> SharedHikeCatalog {
        try await Self.catalog(publishedBy: coordinator())
    }

    /// What the app writes to the App Group, written to a folder of the test's own:
    /// a running widget reads that container.
    static func catalog(publishedBy coordinator: HikeIntentCoordinator) async throws -> SharedHikeCatalog {
        let folder = try Scratch.folder()
        return await SharedStore.$containerOverride.withValue(SharedStore.ContainerOverride { folder }) {
            await SharedHikeCatalogPublisher.publishCatalog(from: coordinator)
            return SharedStore.loadHikeCatalog()
        }
    }

    private func coordinator(storageIsDurable: Bool = true) -> HikeIntentCoordinator {
        HikeIntentCoordinator(
            recorder: Fixture.recorder(in: container),
            container: container,
            clock: { [now] in now },
            storageIsDurable: storageIsDurable
        )
    }

    /// Saved, because the coordinator reads through a fresh `ModelContext`.
    @discardableResult private func insert(
        title: String,
        daysAgo: Int = 0,
        distanceMeters: Double = 1000,
        configure: (Hike) -> Void = { _ in /* no-op */ }
    ) throws -> UUID {
        let hike = Hike(title: title, distanceMeters: distanceMeters)
        context.insert(hike)
        hike.date = now.addingTimeInterval(-Double(daysAgo) * 24 * 3600)
        configure(hike)
        try context.save()
        return hike.id
    }
}
