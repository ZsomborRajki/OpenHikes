//
//  SheetRouteTests.swift
//  OpenHikesTests
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

@Suite("Sheet route")
struct SheetRouteTests {
    @Test("reopening recording pops anything pushed above it")
    func reopensExistingRecording() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        var path: [SheetRoute] = [.recording, .hike(hike)]

        SheetRoute.reopenRecording(in: &path)

        #expect(path == [.recording])
    }

    @Test("opening recording replaces finished-trail navigation")
    func recordingReplacesFinishedTrail() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        var path: [SheetRoute] = [.hike(hike)]

        SheetRoute.reopenRecording(in: &path)

        #expect(path == [.recording])
    }

    @Test("opening recording selects its durable hike entry")
    func recordingSelectsItsHike() throws {
        let context = try Fixture.modelContext()
        let previous = Fixture.hike(in: context, title: "Imported")
        let recording = Fixture.hike(in: context, title: "Morning Hike", route: []) { hike in
            hike.isRecording = true
        }
        var selectedHike: Hike? = previous
        var path: [SheetRoute] = [.hike(previous)]

        path = SheetRoute.openRecording(hike: recording, selectedHike: &selectedHike)

        #expect(selectedHike?.id == recording.id)
        #expect(path == [.recording])
    }

    /// The map's capsule can stop a recording with one of the walk's own
    /// screens over its screen, so throwing the walk away takes those too.
    @Test("discarding a recording takes its screen and every screen about its draft")
    func discardedRecordingTakesItsScreens() throws {
        let context = try Fixture.modelContext()
        let draft = Fixture.hike(in: context, title: "Morning Hike", route: []) { $0.isRecording = true }
        let other = Fixture.hike(in: context, title: "Valley Walk")
        var selectedHike: Hike? = draft
        var path: [SheetRoute] = [.hike(other), .recording, .place(draft, UUID()), .placesNearby(draft)]

        let wasSelected = SheetRoute.removeDiscardedRecording(draft.id, selectedHike: &selectedHike, from: &path)

        #expect(path == [.hike(other)])
        #expect(wasSelected)
        #expect(selectedHike == nil)
    }

    @Test("a recording with no draft takes only its own screen")
    func discardedRecordingWithoutADraft() throws {
        let context = try Fixture.modelContext()
        let other = Fixture.hike(in: context, title: "Valley Walk")
        var selectedHike: Hike? = other
        var path: [SheetRoute] = [.recording, .hike(other)]

        let wasSelected = SheetRoute.removeDiscardedRecording(nil, selectedHike: &selectedHike, from: &path)

        #expect(path == [.hike(other)])
        #expect(!wasSelected)
        #expect(selectedHike?.id == other.id)
    }

    @Test("deleting a hike takes its place screens, place form and route style with it")
    func aHikesScreensBelongToIt() throws {
        let context = try Fixture.modelContext()
        let deleted = Fixture.hike(in: context, title: "Ridge Loop")
        let survivor = Fixture.hike(in: context, title: "Valley Walk")
        let path: [SheetRoute] = [
            .hike(deleted),
            .place(deleted, UUID()),
            .newPlace(deleted, HikePlaceSpot(CLLocationCoordinate2D(latitude: 47.6, longitude: 12.9))),
            .placesAround(deleted),
            .placesNearby(deleted),
            .routeStyle(deleted),
            .routeEdit(deleted),
            .hike(survivor),
        ]

        let remaining = path.filter { !$0.shows(hikeID: deleted.id) }

        #expect(remaining == [.hike(survivor)])
    }

    /// A walk's summary is its hike's screen, so deleting the hike pops it —
    /// through the rule `MapSheet.delete` itself calls.
    @Test("deleting a hike pops its walk summaries with it")
    func walkRouteBelongsToItsHike() throws {
        let context = try Fixture.modelContext()
        let deleted = Fixture.hike(in: context, title: "Ridge Loop")
        let survivor = Fixture.hike(in: context, title: "Valley Walk")
        let walk = HikeWalk(
            hikeID: deleted.id,
            startedAt: .now,
            endedAt: .now,
            activeSeconds: 600,
            coveredIntervals: [0, 500],
            furthestDistanceMeters: 500,
            routeDistanceMeters: 1000,
            endReason: .ended
        )
        context.insert(walk)
        walk.hike = deleted
        let survivorWalk = HikeWalk(
            hikeID: survivor.id,
            startedAt: .now,
            endedAt: .now,
            activeSeconds: 600,
            coveredIntervals: [0, 500],
            furthestDistanceMeters: 500,
            routeDistanceMeters: 1000,
            endReason: .ended
        )
        context.insert(survivorWalk)
        survivorWalk.hike = survivor
        var selectedHike: Hike? = deleted
        var path: [SheetRoute] = [.hike(deleted), .walk(walk), .hike(survivor), .walk(survivorWalk)]

        let wasSelected = SheetRoute.removeHike(deleted.id, selectedHike: &selectedHike, from: &path)

        #expect(wasSelected)
        #expect(path == [.hike(survivor), .walk(survivorWalk)])
        #expect(SheetRoute.walk(walk).shows(hikeID: deleted.id))
        #expect(!SheetRoute.walk(walk).shows(hikeID: survivor.id))
    }

    @Test("recording is nobody's hike screen")
    func recordingShowsNoHike() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)

        #expect(SheetRoute.recording.shows(hikeID: hike.id) == false)
    }

    /// Hashing agrees with equality, which is what `NavigationStack` keys a
    /// pushed screen by: two pushes of one place are one screen, and a place
    /// is not its hike's screen just because they share a hike.
    @Test("a route hashes the way it compares")
    func routesHashAsTheyCompare() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let id = UUID()
        let routes: Set<SheetRoute> = [
            .place(hike, id),
            .place(hike, id),
            .hike(hike),
            .routeStyle(hike),
            .routeStyle(hike),
            .routeEdit(hike),
            .routeEdit(hike),
            .recording,
            .trailDraft,
            .placesAround(hike),
            .placesNearby(hike),
            .placesNearby(hike),
        ]
        #expect(routes.count == 8)
        #expect(SheetRoute.placesAround(hike) != .placesNearby(hike))
        #expect(SheetRoute.routeEdit(hike) != .routeStyle(hike))
        #expect(!routes.contains(.routeEdit(Fixture.hike(in: context))))
        #expect(routes.contains(.routeStyle(hike)))
        #expect(!routes.contains(.routeStyle(Fixture.hike(in: context))))
        #expect(routes.contains(.place(hike, id)))
        #expect(!routes.contains(.place(hike, UUID())))
    }
}
