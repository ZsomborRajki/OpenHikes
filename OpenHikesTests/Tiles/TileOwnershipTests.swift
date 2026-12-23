//
//  TileOwnershipTests.swift
//  OpenHikesTests
//
//  Cache keys are purely geographic — two hikes in the same valley claim
//  literally the same tiles. So "delete this hike" can't mean "delete this
//  hike's tiles": it has to mean "delete the tiles nothing else still needs".
//
//  Getting this wrong is invisible until someone is out of signal: the
//  surviving hike still lists the tiles in its manifest, still reports them
//  as stored, and simply has no map where it used to.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

@Suite("Tile ownership")
struct TileOwnershipTests {
    private let context: ModelContext

    init() throws {
        context = try Fixture.modelContext()
    }

    private static let near = "osm/14/8723/5685"
    private static let shared = "osm/9/272/177"
    private static let elsewhere = "osm/14/8800/5700"

    private func hike(_ title: String, saving keys: String...) -> Hike {
        Fixture.hike(in: context, title: title) { $0.autoSavedTileKeys = keys }
    }

    @Test("a hike that never saved anything claims nothing")
    func nothingStored() {
        let hike = Fixture.hike(in: context)
        #expect(!hike.hasStoredTiles)
        #expect(TileOwnership(hike).tileKeys.isEmpty)
    }

    @Test("a hike claims exactly the tiles saved for it")
    func autoSavedClaim() {
        let ridge = hike("Ridge", saving: Self.near, Self.shared)
        #expect(ridge.hasStoredTiles)
        #expect(TileOwnership(ridge).tileKeys == [Self.near, Self.shared])
    }

    /// The case the whole type exists for.
    @Test("tiles two hikes share are not freed when one is deleted")
    func sharedTilesSurvive() throws {
        let doomed = hike("Doomed", saving: Self.near, Self.shared)
        let survivor = hike("Survivor", saving: Self.elsewhere, Self.shared)

        let deletionPlan = try #require(StoredTileDeletionPlan(removing: doomed, among: [doomed, survivor]))
        #expect(deletionPlan.exclusiveTileKeys() == [Self.near])
    }

    /// …and the converse: a hike elsewhere must actually reclaim its space,
    /// or "Delete" quietly frees nothing.
    @Test("a hike somewhere else reclaims all of its own tiles")
    func unsharedTilesAreFreed() throws {
        let doomed = hike("Doomed", saving: Self.near, Self.shared)
        let neighbor = hike("Elsewhere", saving: Self.elsewhere)

        let deletionPlan = try #require(StoredTileDeletionPlan(removing: doomed, among: [doomed, neighbor]))
        #expect(deletionPlan.exclusiveTileKeys() == [Self.near, Self.shared])
    }

    /// Hikes that never saved anything are skipped by the delete path
    /// (`hasStoredTiles`), and must not affect the answer either way.
    @Test("hikes with no stored tiles don't hold anything back")
    func emptySurvivorsDontBlock() {
        let doomed = TileOwnership(hike("Doomed", saving: Self.near))
        let bystander = TileOwnership(Fixture.hike(in: context, title: "Bystander"))
        #expect(doomed.exclusiveTileKeys(against: [bystander]) == [Self.near])
    }

    @Test("a library's claim is every hike's")
    func claimedKeysAreTheUnion() throws {
        let hikes = [
            hike("Ridge", saving: Self.near, Self.shared),
            hike("Valley", saving: Self.elsewhere, Self.shared),
            Fixture.hike(in: context, title: "Never saved"),
        ]
        #expect(try TileOwnership.claims(of: hikes).claimedKeys == [Self.near, Self.shared, Self.elsewhere])
    }

    /// A snapshot is taken on the main actor and then used off it — it has to
    /// keep answering from its own copy, not from a live model that may have
    /// changed (or been deleted) since.
    @Test("a snapshot answers from the state it captured")
    func snapshotIsIndependent() {
        let ridge = hike("Ridge", saving: Self.near)
        let ownership = TileOwnership(ridge)
        ridge.autoSavedTileKeys = []
        #expect(ownership.tileKeys == [Self.near])
    }
}
