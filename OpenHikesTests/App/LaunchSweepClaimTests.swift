//
//  LaunchSweepClaimTests.swift
//  OpenHikesTests
//

@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

/// The two sweeps of files that run at launch, and the one rule
/// they share: **a fetch that fails sweeps nothing.**
///
/// Both hand a claim set to code whose entire job is deleting what is not in
/// it — `TileCache.trimCache(claimedBy:)` and
/// `HikePhotoStore.reclaimOrphans(claimedBy:)` — and neither can tell an
/// honestly empty set from one produced by a failure. An empty set therefore
/// authorizes deleting every durably saved tile and every photo in the app,
/// which is why the claim assembly throws instead.
@Suite("Launch sweep claims")
struct LaunchSweepClaimTests {
    private enum FetchFailure: Error { case unavailable }

    @Test("a failed hike fetch yields no tile claim set at all")
    func failedTileFetchIsNotAnEmptySet() {
        #expect(throws: FetchFailure.self) {
            // [] would authorize deleting every durably saved tile.
            try OpenHikesModel.tileClaims { throw FetchFailure.unavailable }
        }
    }

    /// A claim is in the hike's ``HikeLocalState``, whose own fetch can fail.
    @Test("one hike whose record cannot be read yields no tile claim set at all")
    func failedRecordFetchIsNotAnEmptyClaim() throws {
        let context = try Fixture.modelContext()
        let readable = Fixture.hike(in: context, title: "Read already") { hike in
            hike.autoSavedTileKeys = ["osm/14/8724/5685@2.0"]
        }
        let unreadable = Fixture.hike(in: context, title: "Not read yet") { hike in
            hike.autoSavedTileKeys = ["osm/14/8723/5685@2.0"]
        }
        unreadable.cachedLocalState = nil

        #expect(throws: FetchFailure.self) {
            // Without its tiles, the trim would delete them.
            try HikeLocalState.$lookupFault.withValue(.init(FetchFailure.unavailable)) {
                try OpenHikesModel.tileClaims { [readable, unreadable] }
            }
        }
    }

    @Test("a failed hike fetch yields no photo claim set at all")
    func failedPhotoFetchIsNotAnEmptySet() {
        #expect(throws: FetchFailure.self) {
            // [] would authorize deleting every photo in the app.
            try OpenHikesModel.photoClaims { throw FetchFailure.unavailable }
        }
    }

    /// The other side of it: a store that genuinely holds nothing still
    /// answers, so a first launch is not mistaken for a broken one.
    @Test("an empty store still produces claim sets, just empty ones")
    func emptyStoreStillSweeps() throws {
        let context = try Fixture.modelContext()

        let claims = try OpenHikesModel.tileClaims {
            try context.fetch(FetchDescriptor<Hike>())
        }
        let claimed = try OpenHikesModel.photoClaims {
            try context.fetch(FetchDescriptor<Hike>())
        }

        #expect(claims.isEmpty)
        #expect(claimed.isEmpty)
    }

    @Test("exactly the tiles hikes hold are claimed, and every photo file is")
    func claimsCoverStoredTilesAndBothPhotoFiles() throws {
        let context = try Fixture.modelContext()
        let withTiles = Fixture.hike(in: context, title: "Saved") { hike in
            hike.autoSavedTileKeys = ["osm/14/8723/5685@2.0"]
        }
        _ = Fixture.hike(in: context, title: "Nothing saved")
        let photo = HikePhoto()
        withTiles.photos.append(photo)

        let claims = try OpenHikesModel.tileClaims {
            try context.fetch(FetchDescriptor<Hike>())
        }
        let claimed = try OpenHikesModel.photoClaims {
            try context.fetch(FetchDescriptor<Hike>())
        }

        #expect(Array(claims.joined()) == ["osm/14/8723/5685@2.0"])
        // Both files, not just the picture: a thumbnail left unclaimed is
        // deleted by the sweep and silently re-rendered on next view.
        #expect(claimed.contains(photo.fileName))
        #expect(claimed.contains(photo.thumbnailFileName))
    }
}
