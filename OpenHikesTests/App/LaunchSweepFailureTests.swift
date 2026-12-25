//
//  LaunchSweepFailureTests.swift
//  OpenHikesTests
//
//  The launch's tile trim when the claim fetch fails. It has to sweep nothing,
//  for the reason in `OpenHikesModel+LaunchSweeps.swift`, and it is handed its
//  fetch because a `ModelContext` cannot be made to throw: a fetch against a
//  schema it does not know returns an empty result.
//  `LaunchPhotoReclaimFailureTests` holds the photo sweep to the same.
//
//  A *failing* sweep runs first, then a *healthy* one that claims one of the
//  two tiles. The healthy one taking the unclaimed tile is the effect waited
//  for, and the claimed tile still being there is the assertion.
//  ``TileCache/scheduleMaintenance(_:)`` is one serial queue, so by then the
//  failing sweep is over too. The photo sweep has no such order, so its test
//  awaits the task it is given.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

/// The failure a `ModelContext` cannot be made to produce.
struct LaunchClaimFetchFailure: Error {}

@Suite("Launch tile trim under a failed claim fetch")
struct LaunchTileTrimFailureTests {
    /// The tile a hike claims, and the one nothing does. Both are written into
    /// the durable directory — `OSMTilesSaved` — because that is where the
    /// stakes are: browsing residue is re-fetched for free, while a tile in
    /// there was saved on purpose for a walk with no signal.
    private static let claimedKey = "osm/14/8723/5685@2.0"
    private static let strayKey = "osm/14/8724/5685@2.0"
    /// What a second hike claims.
    private static let otherClaimedKey = "osm/14/8725/5685@2.0"
    /// Small enough that two tile files exceed it, so the trim's
    /// `total > limit` guard is genuinely crossed rather than skipped.
    private static let trimLimit: Int64 = 1

    private func writeTile(_ key: String, in sandbox: TileSandbox) throws {
        let url = sandbox.savedFile(for: key)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Data("tile bytes".utf8).write(to: url)
    }

    private func exists(_ key: String, in sandbox: TileSandbox) -> Bool {
        FileManager.default.fileExists(atPath: sandbox.savedFile(for: key).path)
    }

    /// The assertion the whole file exists for.
    ///
    /// Ordering is not in question on this side: `TileCache.scheduleMaintenance`
    /// runs its blocks on one serial `DispatchQueue`, so the failing sweep — if
    /// it enqueued anything at all — runs before the healthy one that the wait
    /// below observes.
    @Test("a claim fetch that throws deletes no tile, not even an unclaimed one")
    func failedClaimFetchTrimsNothing() async throws {
        let sandbox = TileSandbox()
        try writeTile(Self.claimedKey, in: sandbox)
        try writeTile(Self.strayKey, in: sandbox)
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context, title: "Downloaded for a walk with no signal")
        hike.autoSavedTileKeys = [Self.claimedKey]
        try #require(hike.hasStoredTiles, "a hike claiming nothing cannot witness anything")

        OpenHikesModel.trimTileCache(sandbox.cache, limit: Self.trimLimit) {
            throw LaunchClaimFetchFailure()
        }
        // Nothing has been enqueued to hop off yet, so this is already true if
        // it is ever going to be.
        #expect(exists(Self.claimedKey, in: sandbox))
        #expect(exists(Self.strayKey, in: sandbox))

        OpenHikesModel.trimTileCache(sandbox.cache, limit: Self.trimLimit) { [hike].compactMap(\.localState) }

        await settleDelegateHop(until: "the trim to have evicted the tile no hike claims") {
            !exists(Self.strayKey, in: sandbox)
        }
        #expect(
            exists(Self.claimedKey, in: sandbox),
            """
            The failed claim fetch swept with an empty claim set. In the app this deletes \
            every tile every hike downloaded for offline use, at launch, silently.
            """
        )
    }

    /// The control. Without it the test above would pass just as happily if
    /// `trimTileCache` had stopped deleting anything at all.
    @Test("a claim fetch that succeeds still evicts what no hike claims, and only that")
    func healthyClaimFetchTrimsTheStrayTile() async throws {
        let sandbox = TileSandbox()
        try writeTile(Self.claimedKey, in: sandbox)
        try writeTile(Self.otherClaimedKey, in: sandbox)
        try writeTile(Self.strayKey, in: sandbox)
        let context = try Fixture.modelContext()
        let hikes = [Self.claimedKey, Self.otherClaimedKey].map { key in
            Fixture.hike(in: context) { $0.autoSavedTileKeys = [key] }
        }

        OpenHikesModel.trimTileCache(sandbox.cache, limit: Self.trimLimit) { hikes.compactMap(\.localState) }

        await settleDelegateHop(until: "the trim to have evicted the unclaimed tile") {
            !exists(Self.strayKey, in: sandbox)
        }
        #expect(exists(Self.claimedKey, in: sandbox))
        #expect(exists(Self.otherClaimedKey, in: sandbox))
    }

    /// And the boundary the guard is *not* allowed to blur: a library with no
    /// hikes in it is an honestly empty claim set, and that one does sweep.
    /// This is precisely the case a `?? []` makes indistinguishable from a
    /// failure, which is why the distinction lives in the type.
    @Test("a library with no hikes is an honest empty claim, and evicts")
    func emptyLibraryStillTrims() async throws {
        let sandbox = TileSandbox()
        try writeTile(Self.strayKey, in: sandbox)

        OpenHikesModel.trimTileCache(sandbox.cache, limit: Self.trimLimit) { [] }

        await settleDelegateHop(until: "the trim to have evicted the tile with no library to claim it") {
            !exists(Self.strayKey, in: sandbox)
        }
    }
}
