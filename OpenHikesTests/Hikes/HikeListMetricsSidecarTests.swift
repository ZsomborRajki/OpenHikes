//
//  HikeListMetricsSidecarTests.swift
//  OpenHikesTests
//
//  A library sweep must enrich the sidecar that already owns a hike's tiles,
//  including a row the UI has inserted but not saved yet. Two rows joined by
//  the same hikeID let a later lookup hide real offline coverage.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import RealModule
import SwiftData
import Testing

@Suite("Library elevation keeps one complete sidecar")
struct HikeListMetricsSidecarTests {
    @Test("a pending first tile claim and an elevation sweep share one durable row")
    func pendingFirstClaimSurvivesElevationFill() async throws {
        let container = try Fixture.modelContainer()
        let context = container.mainContext
        context.autosaveEnabled = false
        let hike = Fixture.hike(in: context)
        try context.save()

        hike.autoSavedTileKeys = ["osm/1/0/0"]
        hike.listOrder = 3
        #expect(hike.localState?.modelContext === context)

        #expect(try await HikeListMetrics.fillElevation(for: [hike.id], in: container))
        try context.save()

        let reader = ModelContext(container)
        let rows = try reader.fetch(FetchDescriptor<HikeLocalState>())
        #expect(rows.count == 1)
        let state = try #require(rows.first)
        #expect(state.hikeID == hike.id)
        #expect(state.autoSavedTileKeys == ["osm/1/0/0"])
        #expect(state.listOrder == 3)
        let climb = try #require(state.climbMeters)
        let descent = try #require(state.descentMeters)
        let measured = HikeRouteStatistics(distanceMeters: hike.distanceMeters, route: hike.route).elevation
        let expectedClimb = try #require(measured.gainMeters)
        let expectedDescent = try #require(measured.lossMeters)
        #expect(climb.isApproximatelyEqual(to: expectedClimb, absoluteTolerance: 1e-6))
        #expect(descent.isApproximatelyEqual(to: expectedDescent, absoluteTolerance: 1e-6))
    }

    @Test("a failed publication preserves pending claims and unrelated edits")
    func failedSaveRestoresOnlyElevationFields() async throws {
        let container = try Fixture.modelContainer()
        let context = container.mainContext
        context.autosaveEnabled = false
        let hike = Fixture.hike(in: context)
        try context.save()
        let measured = await HikeListMetrics.relief(of: [hike.id], in: container)
        hike.autoSavedTileKeys = ["osm/1/0/0"]
        hike.customName = "Keep this edit"
        let other = Fixture.hike(in: context, title: "Keep this insertion")

        #expect(throws: RefusedSave.self) {
            try HikeListMetrics.cacheElevation(measured, in: container) { _ in throw RefusedSave.refused }
        }
        #expect(hike.climbMeters == nil)
        #expect(hike.descentMeters == nil)
        try context.save()

        let reader = ModelContext(container)
        let rows = try reader.fetch(FetchDescriptor<HikeLocalState>())
        #expect(rows.count == 1)
        #expect(rows.first?.autoSavedTileKeys == ["osm/1/0/0"])
        let hikes = try reader.fetch(FetchDescriptor<Hike>())
        #expect(hikes.first { $0.id == hike.id }?.customName == "Keep this edit")
        #expect(hikes.contains { $0.id == other.id })
    }

    @Test("a refused publication puts back the figures it replaced")
    func failedSavePutsOldFiguresBack() async throws {
        let container = try Fixture.modelContainer()
        let context = container.mainContext
        context.autosaveEnabled = false
        let hike = Fixture.hike(in: context)
        hike.climbMeters = 7
        hike.descentMeters = 3
        try context.save()
        let measured = await HikeListMetrics.relief(of: [hike.id], in: container)

        #expect(throws: RefusedSave.self) {
            try HikeListMetrics.cacheElevation(measured, in: container) { _ in throw RefusedSave.refused }
        }

        #expect(hike.climbMeters == 7)
        #expect(hike.descentMeters == 3)
    }

    /// Mirroring cannot forbid two rows of one id.
    @Test("two hikes that share an id are given one row between them")
    func hikesOfOneIDShareARow() async throws {
        let container = try Fixture.modelContainer()
        let context = container.mainContext
        let hike = Fixture.hike(in: context)
        let twin = Fixture.hike(in: context, title: "Twin")
        twin.id = hike.id
        try context.save()

        #expect(try await HikeListMetrics.fillElevation(for: [hike.id], in: container))

        #expect(try ModelContext(container).fetchCount(FetchDescriptor<HikeLocalState>()) == 1)
    }

    @Test("a reopened library is in order of climb before a line is read, and has nothing to write")
    func figuresOutliveTheLaunch() async throws {
        let sandbox = try StoreSandbox()
        let climbs: [Double] = [200, 300, 100]
        let ids = try await sandbox.withStore { context in
            let ids = climbs.map { climb in
                Fixture.hike(in: context, title: "\(climb)", route: [
                    RouteCoordinate(latitude: 47, longitude: 19, elevation: 0),
                    RouteCoordinate(latitude: 47.01, longitude: 19, elevation: climb),
                ]).id
            }
            try context.save()
            #expect(try await HikeListMetrics.fillElevation(for: ids, in: context.container))
            return ids
        }

        try await sandbox.withStore { context in
            let hikes = try context.fetch(FetchDescriptor<Hike>())
            let arranged = HikeListOrder.arrangeAsStored(hikes, activeHikeID: nil, sort: .hilliest)
            #expect(arranged.map(\.title) == ["300.0", "200.0", "100.0"])
            #expect(try await !HikeListMetrics.fillElevation(for: ids, in: context.container))
        }
    }

    /// Read as a missing row, a failed lookup would insert a second one over
    /// the saved claims.
    @Test("a lookup that fails writes nothing, and is not taken for a missing row")
    func failedLookupAddsNoRow() async throws {
        let container = try Fixture.modelContainer()
        let context = container.mainContext
        context.autosaveEnabled = false
        let hike = Fixture.hike(in: context)
        hike.autoSavedTileKeys = ["osm/1/0/0"]
        try context.save()
        let measured = await HikeListMetrics.relief(of: [hike.id], in: container)

        HikeLocalState.$lookupFault.withValue(.init(RefusedSave.refused)) {
            #expect(throws: RefusedSave.self) {
                try HikeListMetrics.cacheElevation(measured, in: container)
            }
        }
        try context.save()

        let rows = try ModelContext(container).fetch(FetchDescriptor<HikeLocalState>())
        #expect(rows.map(\.autoSavedTileKeys) == [["osm/1/0/0"]])
        #expect(rows.first?.climbMeters == nil)
    }

    private enum RefusedSave: Error {
        case refused
    }
}
