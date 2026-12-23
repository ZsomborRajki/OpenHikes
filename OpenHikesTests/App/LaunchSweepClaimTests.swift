//
//  LaunchSweepClaimTests.swift
//  OpenHikesTests
//
//  "Launch sweep claims", split out of OpenHikesModelTests.swift so that a
//  file declares one @Suite.
//

@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

/// The two sweeps `OpenHikesView.onAppear` runs at launch, and the one rule
/// they share: **a fetch that fails sweeps nothing.**
///
/// Both hand a claim set to code whose entire job is deleting what is not in
/// it — `TileCache.trimCache(claimedBy:)` and
/// `HikePhotoStore.reclaimOrphans(claimedBy:)` — and neither can tell an
/// honestly empty set from one produced by a failure, which is why the claim
/// assembly throws instead.
@Suite("Launch sweep claims")
struct LaunchSweepClaimTests {
    private enum FetchFailure: Error { case unavailable }

    @Test("a failed sidecar fetch yields no tile claim set at all")
    func failedTileFetchIsNotAnEmptySet() {
        #expect(throws: FetchFailure.self) {
            // [] would authorize deleting every durably saved tile.
            try OpenHikesModel.tileClaims { throw FetchFailure.unavailable }
        }
    }

    @Test("a failed hike fetch yields no photo claim set at all")
    func failedPhotoFetchIsNotAnEmptySet() {
        #expect(throws: FetchFailure.self) {
            // [] would claim no photo in the app.
            try OpenHikesModel.photoClaims { throw FetchFailure.unavailable }
        }
    }

    /// The other side of it: a store that genuinely holds nothing still
    /// answers, so a first launch is not mistaken for a broken one.
    @Test("an empty store still produces claim sets, just empty ones")
    func emptyStoreStillSweeps() throws {
        let context = try Fixture.modelContext()

        let claims = try OpenHikesModel.tileClaims {
            try context.fetch(FetchDescriptor<HikeLocalState>())
        }
        let claimed = try OpenHikesModel.photoClaims {
            try context.fetch(FetchDescriptor<Hike>())
        }

        #expect(claims.isEmpty)
        #expect(claimed.isEmpty)
    }

    @Test("every tile a hike holds is claimed, and every photo file")
    func claimsCoverStoredTilesAndBothPhotoFiles() throws {
        let context = try Fixture.modelContext()
        let withTiles = Fixture.hike(in: context, title: "Saved") { hike in
            hike.autoSavedTileKeys = ["osm/14/8723/5685@2.0"]
        }
        _ = Fixture.hike(in: context, title: "Nothing saved")
        let photo = HikePhoto()
        withTiles.photos.append(photo)

        let claims = try OpenHikesModel.tileClaims {
            try context.fetch(FetchDescriptor<HikeLocalState>())
        }
        let claimed = try OpenHikesModel.photoClaims {
            try context.fetch(FetchDescriptor<Hike>())
        }

        #expect(claims == ["osm/14/8723/5685@2.0"])
        // Both files, not just the picture: a thumbnail left unclaimed is
        // deleted by the sweep and silently re-rendered on next view.
        #expect(claimed.contains(photo.fileName))
        #expect(claimed.contains(photo.thumbnailFileName))
    }

    /// Signing out of iCloud takes the hikes off the device and leaves their
    /// sidecars, which go on counting these keys against each hike's quota.
    @Test("a hike that is missing keeps its claim on its tiles")
    func missingHikeKeepsItsTiles() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context) { $0.autoSavedTileKeys = ["osm/14/8723/5685@2.0"] }
        context.delete(hike)
        try context.save()

        let claims = try OpenHikesModel.tileClaims {
            try context.fetch(FetchDescriptor<HikeLocalState>())
        }

        #expect(claims == ["osm/14/8723/5685@2.0"])
    }
}
