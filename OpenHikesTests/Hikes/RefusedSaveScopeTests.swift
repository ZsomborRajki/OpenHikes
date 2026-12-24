//
//  RefusedSaveScopeTests.swift
//  OpenHikesTests
//
//  A refused *Edit Route* save, or a refused deletion, takes back its own
//  change and nothing else. Both are made in the shared main context, where a
//  rename, a new hike or the tile claims auto-save folds in may be waiting for
//  the next save. So each commits what is pending first, and its rollback has
//  only its own change to take.
//
//  Every test runs twice. With every save refused, as on a full disk, the rest
//  has to stay pending for the save that lands once space is freed. With only
//  the operation's own commit refused, the rollback has to stop at it. A later
//  save that succeeds, read back through a fresh context, is the evidence.
//
//  Autosave is off, so that nothing commits behind the test's back.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

@MainActor
@Suite("A refused save takes back only its own change")
struct RefusedSaveScopeTests {
    private struct Refused: Error {}

    private enum Line {
        static let longitude: Double = 12.86
        static let south: Double = 47.6300
        static let middle: Double = 47.6320
        static let north: Double = 47.6340
    }

    /// Inside the ridge fixture's own corridor, or auto-save would not claim
    /// it.
    nonisolated private static let corridorTileKey = "osm/14/2638/6357@2.0-pending"
    nonisolated private static let corridorTile = (z: 14, x: 2638, y: 6357)

    private static func save(
        refusingEverySave refusesEverySave: Bool,
        orEach carriesOperation: @escaping (ModelContext) -> Bool
    ) -> (ModelContext) throws -> Void {
        { context in
            if refusesEverySave || carriesOperation(context) { throw Refused() }
            try context.save()
        }
    }

    private static func mainContext(of container: ModelContainer) -> ModelContext {
        let context = container.mainContext
        context.autosaveEnabled = false
        return context
    }

    /// The hiker's own work, left pending beside the operation.
    private struct PendingWork {
        let renamedID: UUID
        let inserted: Hike
        let insertedID: UUID

        init(beside renamed: Hike, in context: ModelContext) {
            renamedID = renamed.id
            renamed.customName = "Renamed meanwhile"
            inserted = Fixture.hike(in: context, title: "Added meanwhile")
            insertedID = inserted.id
        }

        func expectKept(in context: ModelContext, hikesOnDisk: Int) throws {
            #expect(inserted.modelContext === context, "the inserted hike is still in the context")
            try context.save()
            let stored = try ModelContext(context.container).fetch(FetchDescriptor<Hike>())
            #expect(stored.count == hikesOnDisk)
            #expect(stored.first { $0.id == renamedID }?.customName == "Renamed meanwhile")
            #expect(stored.first { $0.id == insertedID }?.title == "Added meanwhile")
        }
    }

    // MARK: Edit Route

    @Test("a refused route edit keeps the hiker's other pending work", arguments: [true, false])
    func aRefusedEditKeepsPendingWork(refusesEverySave: Bool) throws {
        let container = try Fixture.modelContainer()
        let context = Self.mainContext(of: container)
        let hike = try Self.measuredTrail(in: context)
        let other = Fixture.hike(in: context, title: "Other hike")
        try context.save()
        let route = hike.route
        let pending = PendingWork(beside: other, in: context)

        let editedID = hike.id
        let outcome = RouteEditSave.write(
            try Self.middleThird(of: route),
            to: hike,
            replacing: route,
            in: context,
            save: Self.save(refusingEverySave: refusesEverySave) { context in
                context.changedModelsArray.contains { ($0 as? Hike)?.id == editedID }
            }
        )

        #expect(outcome == .refused(.notSaved))
        #expect(hike.route == route)
        #expect(hike.routeEditData == nil)
        #expect(other.customName == "Renamed meanwhile")
        try pending.expectKept(in: context, hikesOnDisk: 3)
        let stored = try #require(
            try ModelContext(container).fetch(FetchDescriptor<Hike>()).first { $0.id == editedID }
        )
        #expect(stored.route == route, "the refused edit is not what the later save writes")
        #expect(stored.routeEditData == nil)
    }

    // MARK: Deletion

    @Test("a refused deletion keeps the hiker's other pending work", arguments: [true, false])
    func aRefusedDeletionKeepsPendingWork(refusesEverySave: Bool) throws {
        let container = try Fixture.modelContainer()
        let context = Self.mainContext(of: container)
        let photos = PhotoStoreSandbox()
        let doomed = Fixture.hike(in: context, title: "On its way out") { $0.listOrder = 1 }
        let other = Fixture.hike(in: context, title: "Other hike")
        try context.save()
        let pending = PendingWork(beside: other, in: context)

        let doomedID = doomed.id
        #expect(throws: Refused.self) {
            try HikeDeletion.delete(
                [doomed],
                store: photos.store,
                save: Self.save(refusingEverySave: refusesEverySave) { context in
                    context.deletedModelsArray.contains { ($0 as? Hike)?.id == doomedID }
                }
            )
        }

        #expect(doomed.isAttached)
        #expect(doomed.listOrder == 1, "and its sidecar with it")
        #expect(other.customName == "Renamed meanwhile")
        try pending.expectKept(in: context, hikesOnDisk: 3)
        let stored = try ModelContext(container).fetch(FetchDescriptor<Hike>())
        #expect(stored.first { $0.id == doomedID }?.listOrder == 1)
    }

    /// They are deleted by hand and not by the cascade, whose rollback crashes
    /// on iOS 18: see `HikeDeletion`'s `ChildRows`.
    @Test("a refused deletion keeps the hike's walks and places", arguments: [true, false])
    func aRefusedDeletionKeepsTheHikesRows(refusesEverySave: Bool) throws {
        let container = try Fixture.modelContainer()
        let context = Self.mainContext(of: container)
        let photos = PhotoStoreSandbox()
        let doomed = Fixture.hike(in: context, title: "Walked")
        doomed.addPlaces([TrailPlace(latitude: Line.middle, longitude: Line.longitude, name: "Spring")], in: context)
        let walk = HikeWalk(
            hikeID: doomed.id,
            startedAt: .now,
            endedAt: .now,
            activeSeconds: 60,
            coveredIntervals: [0, 10],
            furthestDistanceMeters: 10,
            routeDistanceMeters: 10,
            endReason: .ended
        )
        context.insert(walk)
        walk.hike = doomed
        let other = Fixture.hike(in: context, title: "Other hike")
        try context.save()
        let pending = PendingWork(beside: other, in: context)

        let doomedID = doomed.id
        #expect(throws: Refused.self) {
            try HikeDeletion.delete(
                [doomed],
                store: photos.store,
                save: Self.save(refusingEverySave: refusesEverySave) { context in
                    context.deletedModelsArray.contains { ($0 as? Hike)?.id == doomedID }
                }
            )
        }

        #expect(doomed.isAttached)
        #expect(doomed.walks?.count == 1)
        #expect(doomed.places.map(\.name) == ["Spring"])
        // A later save writes the hike again, and on iOS 18 its lists were
        // written empty.
        doomed.customName = "Kept"
        try pending.expectKept(in: context, hikesOnDisk: 3)
        let stored = try #require(
            try ModelContext(container).fetch(FetchDescriptor<Hike>()).first { $0.id == doomedID }
        )
        #expect(stored.walks?.count == 1)
        #expect(stored.places.map(\.name) == ["Spring"])
    }

    /// The deletion first folds the browsed hike's pending tiles into its
    /// manifest, and those keys are then nowhere else. A rollback that took the
    /// fold back would leave tiles no hike claims, for the next launch's trim
    /// to delete.
    @Test("a refused deletion keeps the tile the browsed hike has only just saved", arguments: [true, false])
    func aRefusedDeletionKeepsTheSurvivorsNewestTile(refusesEverySave: Bool) async throws {
        let container = try Fixture.modelContainer()
        let context = Self.mainContext(of: container)
        let sandbox = TileSandbox()
        let photos = PhotoStoreSandbox()
        let controller = AutoSaveController(store: sandbox.store, drainInterval: nil)
        let doomed = Fixture.hike(in: context, title: "On its way out")
        let survivor = Fixture.hike(in: context, title: "Being browsed")
        try context.save()
        controller.hikeSelectionChanged(to: survivor)
        await controller.waitForActivation()
        try sandbox.browse(key: Self.corridorTileKey)
        let store = sandbox.store
        await offMain {
            store.considerPersisting(
                key: Self.corridorTileKey,
                z: Self.corridorTile.z,
                x: Self.corridorTile.x,
                y: Self.corridorTile.y
            )
        }
        try #require(sandbox.isSaved(Self.corridorTileKey), "precondition: the tile is durable")
        try #require(survivor.autoSavedTileKeys.isEmpty, "precondition: claimed only by the pending set")

        let doomedID = doomed.id
        let outcome = HikeDeletion.delete(
            doomed,
            among: [doomed, survivor],
            autoSave: controller,
            storageIsDurable: true,
            store: photos.store,
            save: Self.save(refusingEverySave: refusesEverySave) { context in
                context.deletedModelsArray.contains { ($0 as? Hike)?.id == doomedID }
            }
        )

        guard case .refused = outcome else {
            Issue.record("a save that threw must be reported as a refusal")
            return
        }
        #expect(survivor.autoSavedTileKeys == [Self.corridorTileKey])
        try context.save()
        let survivorID = survivor.id
        let stored = try #require(
            try ModelContext(container).fetch(FetchDescriptor<Hike>()).first { $0.id == survivorID }
        )
        #expect(stored.autoSavedTileKeys == [Self.corridorTileKey])
    }

    /// The doomed hike's own fold is on disk before the deletion is tried, so
    /// the rollback brings it back with the sidecar, and restoring auto-save
    /// must not add it twice.
    @Test("a refused deletion gives the auto-saving hike its claim back once", arguments: [true, false])
    func aRefusedDeletionRestoresTheClaimOnce(refusesEverySave: Bool) async throws {
        let container = try Fixture.modelContainer()
        let context = Self.mainContext(of: container)
        let sandbox = TileSandbox()
        let photos = PhotoStoreSandbox()
        let controller = AutoSaveController(store: sandbox.store, drainInterval: nil)
        let hike = Fixture.hike(in: context)
        try context.save()
        controller.hikeSelectionChanged(to: hike)
        await controller.waitForActivation()
        try sandbox.browse(key: Self.corridorTileKey)
        let store = sandbox.store
        await offMain {
            store.considerPersisting(
                key: Self.corridorTileKey,
                z: Self.corridorTile.z,
                x: Self.corridorTile.x,
                y: Self.corridorTile.y
            )
        }
        try #require(hike.autoSavedTileKeys.isEmpty, "precondition: claimed only by the pending set")

        let hikeID = hike.id
        let outcome = HikeDeletion.delete(
            hike,
            among: [hike],
            autoSave: controller,
            storageIsDurable: true,
            store: photos.store,
            save: Self.save(refusingEverySave: refusesEverySave) { context in
                context.deletedModelsArray.contains { ($0 as? Hike)?.id == hikeID }
            }
        )

        guard case .refused = outcome else {
            Issue.record("a save that threw must be reported as a refusal")
            return
        }
        #expect(hike.autoSavedTileKeys == [Self.corridorTileKey])
        #expect(controller.isSaving(for: hike))
        try context.save()
        let stored = try #require(
            try ModelContext(container).fetch(FetchDescriptor<Hike>()).first { $0.id == hikeID }
        )
        #expect(stored.autoSavedTileKeys == [Self.corridorTileKey])
    }
}

// MARK: - What a refused edit leaves pending

extension RefusedSaveScopeTests {
    nonisolated private static let measuredMeters: Double = 400
    nonisolated private static let measuredClimb: Double = 120
    nonisolated private static let measuredDescent: Double = 80

    /// iOS 27.0 takes every column back, which leaves the edit nothing to
    /// write. iOS 18 takes none, and there each is written back by hand. One
    /// written back for nothing leaves the hike changed in the shared context,
    /// because `@Model` filters no same-value write, and that context's next
    /// save puts it over what another context has saved since.
    @Test("a refused route edit writes back only what its rollback left", arguments: [true, false])
    func aRefusedEditWritesBackOnlyWhatTheRollbackLeft(refusesEverySave: Bool) throws {
        let container = try Fixture.modelContainer()
        let context = Self.mainContext(of: container)
        let hike = try Self.measuredTrail(in: context)
        let before = EditedColumns(hike)

        let editedID = hike.id
        let outcome = RouteEditSave.write(
            try Self.middleThird(of: hike.route),
            to: hike,
            replacing: hike.route,
            in: context,
            save: Self.save(refusingEverySave: refusesEverySave) { context in
                context.changedModelsArray.contains { ($0 as? Hike)?.id == editedID }
            }
        )

        #expect(outcome == .refused(.notSaved))
        #expect(EditedColumns(hike) == before, "every column is back")
        // On iOS 18 nothing was taken back, so everything had to be written.
        guard try Self.rollbackTakesBackWrites() else { return }
        #expect(!hike.hasChanges, "nothing the rollback took back is written again")
        #expect(hike.localState?.hasChanges == false, "nor in the hike's sidecar")

        let elsewhere = ModelContext(container)
        let copy = try #require(try elsewhere.fetch(FetchDescriptor<Hike>()).first { $0.id == editedID })
        copy.surfaceMetersByCategory = ["gravel": Self.measuredMeters]
        try elsewhere.save()
        _ = Fixture.hike(in: context, title: "Added meanwhile")
        try context.save()
        let stored = try #require(
            try ModelContext(container).fetch(FetchDescriptor<Hike>()).first { $0.id == editedID }
        )
        #expect(
            stored.surfaceMetersByCategory == ["gravel": Self.measuredMeters],
            "the breakdown measured elsewhere is not written over"
        )
    }

    /// Every column an edit writes is filled in, beside a place with a
    /// photograph filed under it, which the edit must not touch.
    private static func measuredTrail(in context: ModelContext) throws -> Hike {
        let draft = TrailDraft()
        draft.append(CLLocationCoordinate2D(latitude: Line.south, longitude: Line.longitude))
        draft.append(CLLocationCoordinate2D(latitude: Line.north, longitude: Line.longitude))
        let spring = TrailPlace(latitude: Line.middle, longitude: Line.longitude, name: "Spring")
        draft.addPlaces([spring])
        let hike = try #require(TrailDraftSave.hike(from: draft, named: "Ridge", into: context).hike)
        var photo = HikePhoto()
        photo.placeID = spring.id
        hike.addPhoto(photo)
        hike.surfaceMetersByCategory = ["paved": Self.measuredMeters]
        hike.difficultyMetersByGrade = ["hiking": Self.measuredMeters]
        hike.climbMeters = Self.measuredClimb
        hike.descentMeters = Self.measuredDescent
        hike.elevationRouteRevision = "measured-route"
        try context.save()
        return hike
    }

    /// Writes the line, its length, the original and the edit record, and
    /// empties what was measured along the old line.
    private static func middleThird(of route: [RouteCoordinate]) throws -> EditedLine {
        let length = try #require(RouteTrim.distances(along: route).last)
        return try #require(Fixture.edited(route, keeping: length / 3...length * 2 / 3, replacing: route))
    }

    /// Whether a rollback takes back a column and a list of rows written over
    /// saved ones. Measured: both on iOS 27.0, neither on 18.6.
    private static func rollbackTakesBackWrites() throws -> Bool {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        hike.addPlaces([TrailPlace(latitude: Line.middle, longitude: Line.longitude, name: "Spring")], in: context)
        try context.save()
        hike.customName = "Written"
        hike.trailPoints = []
        context.rollback()
        return hike.customName == nil && hike.places.count == 1
    }
}

/// Every column a route edit writes, and the hike's places and photographs,
/// which it must leave alone.
private struct EditedColumns: Equatable {
    let route: [RouteCoordinate]
    let original: [RouteCoordinate]
    let edit: Data?
    let duration: Double?
    let distance: Double
    let date: Date
    let surface: [String: Double]
    let difficulty: [String: Double]
    let photos: [HikePhoto]
    let places: [String]
    let climb: Double?
    let descent: Double?
    let elevationRevision: String?

    init(_ hike: Hike) {
        route = hike.route
        original = hike.originalRoute
        edit = hike.routeEditData
        duration = hike.durationSeconds
        distance = hike.distanceMeters
        date = hike.date
        surface = hike.surfaceMetersByCategory
        difficulty = hike.difficultyMetersByGrade
        photos = hike.photos
        places = hike.places.map(\.name)
        climb = hike.climbMeters
        descent = hike.descentMeters
        elevationRevision = hike.elevationRouteRevision
    }
}
