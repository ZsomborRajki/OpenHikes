//
//  LaunchPhotoReclaimFailureTests.swift
//  OpenHikesTests
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

/// A photo store rooted in its own directory. Never `HikePhotoStore.shared`,
/// which writes into the host app's Application Support — and these tests
/// delete files on purpose.
///
/// A class rather than a value type so `deinit` does the cleanup, the same
/// arrangement ``TileSandbox`` uses and for the same reason.
nonisolated private final class ReclaimSandbox: Sendable {
    let root: URL
    let store: HikePhotoStore

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("reclaim-sandbox-\(UUID().uuidString)", isDirectory: true)
        store = HikePhotoStore(storageRoot: root)
        try FileManager.default.createDirectory(at: store.directory, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: root)
    }

    func writeFile(_ name: String) throws {
        try Data("photo bytes".utf8).write(to: store.directory.appendingPathComponent(name))
    }

    func exists(_ name: String) -> Bool {
        FileManager.default.fileExists(atPath: store.directory.appendingPathComponent(name).path)
    }
}

/// One hike claiming exactly one of two files on disk.
private struct ClaimedPhotoFixture {
    let sandbox: ReclaimSandbox
    let hike: Hike
    /// The file the hike's photo occupies, which no sweep may ever delete
    /// while that hike exists.
    let claimed: String
    /// The file nothing points at, and the witness that a sweep ran at all.
    let stray: String
}

@Suite("Launch photo reclaim")
struct LaunchPhotoReclaimFailureTests {
    /// What a red run on this suite means, in the terms the user would meet it.
    private static let emptyClaimSetComment: Comment = """
        The failed claim fetch swept with an empty claim set. In the app that ends in deleting \
        every photo file on the device, while the hikes that referenced them stay in the library \
        pointing at nothing.
        """

    /// A hike holding one photo, with that photo's file on disk beside a stray
    /// one that nothing claims.
    private func sandboxWithClaimedPhoto() throws -> ClaimedPhotoFixture {
        let sandbox = try ReclaimSandbox()
        let context = try Fixture.modelContext()
        let photo = HikePhoto()
        let hike = Fixture.hike(in: context, title: "Holds the only claim on a file")
        hike.photos.append(photo)
        let stray = "\(UUID().uuidString).jpg"
        try sandbox.writeFile(photo.fileName)
        try sandbox.writeFile(stray)
        return ClaimedPhotoFixture(sandbox: sandbox, hike: hike, claimed: photo.fileName, stray: stray)
    }

    /// One launch's sweep, finished.
    private func sweep(
        _ sandbox: ReclaimSandbox,
        at launch: Date,
        finding hikes: [Hike]
    ) async throws {
        let sweep = try #require(
            OpenHikesModel.reclaimOrphanedPhotos(from: sandbox.store, now: launch) { hikes }
        )
        await sweep.value
    }

    /// The failing sweep's task is awaited before anything on disk is read.
    /// In the correct implementation there is no task, and awaiting `nil` is a
    /// no-op. Under a `?? []` there *is* one, and awaiting it puts the
    /// destructive sweep before these assertions instead of somewhere after
    /// them.
    @Test("a claim fetch that throws deletes no photo, not even one whose wait is over")
    func failedClaimFetchReclaimsNothing() async throws {
        let fixture = try sandboxWithClaimedPhoto()
        let (sandbox, claimed, stray) = (fixture.sandbox, fixture.claimed, fixture.stray)
        let launches = UnclaimedWait.launchesUntilOver()
        let last = try #require(launches.last)
        for launch in launches.dropLast() {
            try await sweep(sandbox, at: launch, finding: [fixture.hike])
        }

        let refused = OpenHikesModel.reclaimOrphanedPhotos(from: sandbox.store, now: last) {
            throw LaunchClaimFetchFailure()
        }
        await refused?.value

        #expect(refused == nil, "a claim fetch that failed must not reach the store at all")
        #expect(sandbox.exists(claimed), Self.emptyClaimSetComment)
        #expect(sandbox.exists(stray), Self.emptyClaimSetComment)

        // The control, in the same test: the stray was deletable at that launch.
        try await sweep(sandbox, at: last, finding: [fixture.hike])
        #expect(!sandbox.exists(stray))
        #expect(sandbox.exists(claimed), Self.emptyClaimSetComment)
    }

    /// Signing out of iCloud takes the hikes off the device, and the fetch
    /// *succeeds* and finds none. Signing in again brings them back.
    @Test("a library that comes back empty for a while loses no photo")
    func emptiedLibraryKeepsItsPhotos() async throws {
        let fixture = try sandboxWithClaimedPhoto()
        let (sandbox, claimed, stray) = (fixture.sandbox, fixture.claimed, fixture.stray)
        let launches = UnclaimedWait.launchesUntilOver()
        let last = try #require(launches.last)

        for launch in launches.dropLast() {
            try await sweep(sandbox, at: launch, finding: [])
            #expect(sandbox.exists(claimed))
        }
        try await sweep(sandbox, at: last, finding: [fixture.hike])
        #expect(sandbox.exists(claimed))
        #expect(!sandbox.exists(stray), "the control: only the claim kept the other")

        // Signed out once more, the wait starts over.
        for launch in UnclaimedWait.launchesUntilOver(from: last).dropLast() {
            try await sweep(sandbox, at: launch, finding: [])
            #expect(sandbox.exists(claimed))
        }
    }

    /// Deletion is fire-and-forget, so the sweep is the only thing that ever
    /// collects a file it left behind, the last hike's included.
    @Test("a library that stays empty gives its photos up once the wait is over")
    func emptyLibraryStillReclaims() async throws {
        let fixture = try sandboxWithClaimedPhoto()
        let (sandbox, claimed, stray) = (fixture.sandbox, fixture.claimed, fixture.stray)

        for launch in UnclaimedWait.launchesUntilOver() {
            try await sweep(sandbox, at: launch, finding: [])
        }

        #expect(!sandbox.exists(stray))
        #expect(!sandbox.exists(claimed))
    }
}
