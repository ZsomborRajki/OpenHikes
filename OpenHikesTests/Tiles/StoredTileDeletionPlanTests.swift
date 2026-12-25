//
//  StoredTileDeletionPlanTests.swift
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

@Suite("Stored tile deletion plan")
struct StoredTileDeletionPlanTests {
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

    /// The keys a deletion of `doomed` frees.
    private func keysFreed(byDeleting doomed: Hike, among hikes: [Hike]) async throws -> Set<String> {
        let plan = try #require(StoredTileDeletionPlan(removing: doomed, among: hikes))
        return await offMain { plan.exclusiveTileKeys() }
    }

    @Test("a hike that never saved anything claims nothing")
    func nothingStored() throws {
        let hike = Fixture.hike(in: context)
        #expect(!hike.hasStoredTiles)
        #expect(try hike.claimedTileKeys().isEmpty)
    }

    @Test("a hike claims exactly the tiles saved for it")
    func autoSavedClaim() throws {
        let ridge = hike("Ridge", saving: Self.near, Self.shared)
        #expect(ridge.hasStoredTiles)
        #expect(try ridge.claimedTileKeys() == [Self.near, Self.shared])
    }

    /// The case the plan exists for.
    @Test("tiles two hikes share are not freed when one is deleted")
    func sharedTilesSurvive() async throws {
        let doomed = hike("Doomed", saving: Self.near, Self.shared)
        let survivor = hike("Survivor", saving: Self.elsewhere, Self.shared)

        #expect(try await keysFreed(byDeleting: doomed, among: [doomed, survivor]) == [Self.near])
    }

    /// …and the converse: a hike elsewhere must actually reclaim its space,
    /// or "Delete" quietly frees nothing.
    @Test("a hike somewhere else reclaims all of its own tiles")
    func unsharedTilesAreFreed() async throws {
        let doomed = hike("Doomed", saving: Self.near, Self.shared)
        let neighbor = hike("Elsewhere", saving: Self.elsewhere)

        #expect(try await keysFreed(byDeleting: doomed, among: [doomed, neighbor]) == [Self.near, Self.shared])
    }

    @Test("hikes with no stored tiles don't hold anything back")
    func emptySurvivorsDontBlock() async throws {
        let doomed = hike("Doomed", saving: Self.near)
        let bystander = Fixture.hike(in: context, title: "Bystander")

        #expect(try await keysFreed(byDeleting: doomed, among: [bystander, doomed]) == [Self.near])
    }

    @Test("a hike that is missing keeps the tiles it shares with a deleted one")
    func missingHikesTilesSurvive() async throws {
        let doomed = hike("Doomed", saving: Self.near, Self.shared)
        let missing = hike("Taken away with iCloud", saving: Self.elsewhere, Self.shared)
        context.delete(missing)
        try context.save()

        #expect(try await keysFreed(byDeleting: doomed, among: [doomed]) == [Self.near])
    }

    @Test("a library's claims are every hike's")
    func libraryClaimsAreEveryHikes() {
        let hikes = [
            hike("Ridge", saving: Self.near, Self.shared),
            hike("Valley", saving: Self.elsewhere, Self.shared),
        ]
        let claims = OpenHikesModel.tileClaims { hikes.compactMap(\.localState) }
        #expect(claims == [[Self.near, Self.shared], [Self.elsewhere, Self.shared]])
    }

    /// The plan is made on the main actor and used off it — it has to keep
    /// answering from its own copy, not from a live model that may have
    /// changed (or been deleted) since.
    @Test("a plan answers from the state it captured")
    func planIsIndependent() async throws {
        let doomed = hike("Doomed", saving: Self.near, Self.shared)
        let survivor = hike("Survivor", saving: Self.shared)
        let plan = try #require(StoredTileDeletionPlan(removing: doomed, among: [doomed, survivor]))
        doomed.autoSavedTileKeys = []
        survivor.autoSavedTileKeys = []
        #expect(await offMain { plan.exclusiveTileKeys() } == [Self.near])
    }
}
