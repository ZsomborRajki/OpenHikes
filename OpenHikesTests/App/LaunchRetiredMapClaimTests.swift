//
//  LaunchRetiredMapClaimTests.swift
//  OpenHikesTests
//
//  The launch sweep that takes a retired map's tiles out of the hikes' claims.
//  A claim counts against the hike's auto-save cap whether or not its file is
//  there, so one left behind would stop that hike saving another map.
//

@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

@Suite("Launch sweep of claims on retired maps")
struct LaunchRetiredMapClaimTests {
    private struct Refused: Error {}

    private static let current = ["osm/14/8723/5685@2.0", "osm_terrain/14/8723/5685@2.0"]
    private static let retired = [
        "stadia_outdoors/14/8723/5685@2.0",
        "stadia_stamen_terrain/14/8723/5685@2.0",
        "thunderforest_outdoors/14/8723/5685@2.0",
    ]

    @Test("a hike lets go of a retired map's tiles and keeps every other map's")
    func retiredClaimsAreReleased() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context) { $0.autoSavedTileKeys = Self.retired + Self.current }

        try sweep(context)

        #expect(hike.autoSavedTileKeys == Self.current)
        #expect(!context.hasChanges, "the release is saved, not left pending")
    }

    @Test("a library with nothing to release is not saved again")
    func nothingToReleaseSavesNothing() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context) { $0.autoSavedTileKeys = Self.current }
        var saves = 0

        OpenHikesModel.releaseClaimsOnRetiredMaps(
            fetchingLocalStates: { try context.fetch(FetchDescriptor<HikeLocalState>()) },
            save: { saves += 1 }
        )

        #expect(saves == 0)
        #expect(hike.autoSavedTileKeys == Self.current)
    }

    @Test("a save the store refuses puts the claims back")
    func refusedSaveKeepsTheClaims() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context) { $0.autoSavedTileKeys = Self.retired + Self.current }

        OpenHikesModel.releaseClaimsOnRetiredMaps(
            fetchingLocalStates: { try context.fetch(FetchDescriptor<HikeLocalState>()) },
            save: { throw Refused() }
        )

        #expect(hike.autoSavedTileKeys == Self.retired + Self.current)
    }

    private func sweep(_ context: ModelContext) throws {
        try context.save()
        OpenHikesModel.releaseClaimsOnRetiredMaps(
            fetchingLocalStates: { try context.fetch(FetchDescriptor<HikeLocalState>()) },
            save: { try context.save() }
        )
    }
}
