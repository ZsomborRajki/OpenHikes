//
//  HikePlaceExportOrderTests.swift
//  OpenHikesTests
//
//  A hike's places in what is written of it: a GPX file, the archive's own and
//  a link's document list them in the order the hike's screen comes to, also
//  while the screen still waits to hear where one of them stands.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

@MainActor
@Suite("The order of a hike's places in a file or a link")
struct HikePlaceExportOrderTests {
    private enum Line {
        static let south = 47.60
        static let longitude = 12.98
        /// Along the line, one point to the next.
        static let step = 0.001
    }

    private let context: ModelContext
    private let hike: Hike
    /// The line as the hike's screen read it.
    private let route: [RouteCoordinate]
    /// Past its budget with any place, so nothing is measured in a read.
    private let rows = HikePlaceRows(budget: 0)

    init() throws {
        route = (0..<20).map { index in
            RouteCoordinate(latitude: Line.south + Double(index) * Line.step, longitude: Line.longitude)
        }
        context = try Fixture.modelContext()
        hike = Fixture.hike(in: context, route: route)
        try context.save()
    }

    /// Marks a place `steps` points up the line, a second after the one before.
    private func mark(_ name: String, at steps: Double) {
        let place = TrailPlace(latitude: Line.south + steps * Line.step, longitude: Line.longitude, name: name)
        #expect(hike.addPlace(place, in: context, now: Date(timeIntervalSince1970: Double(hike.places.count))))
    }

    /// The names in the order the hike's screen lists them by now.
    private func listed() -> [String] {
        hike.orderedPlaces(along: route, preparedBy: rows).map(\.place.name)
    }

    private func measured(_ revision: Int) async {
        _ = listed()
        await settleDelegateHop(until: "the screen's places are measured") { rows.revision == revision }
    }

    /// What the *Share* row hands on with the hike's places.
    private func anchors() -> [UUID: TrailPlaceAnchor] {
        hike.placeAnchors(along: route, preparedBy: rows)
    }

    private func track() -> GPXExport.Track {
        GPXExport.Track(hike: hike, route: route, placeAnchors: anchors())
    }

    private func names(inFileOf track: GPXExport.Track) throws -> [String] {
        try GPXImport.track(reimporting: track).places.map(\.name)
    }

    /// With the day and the length fixed, so that the digest is too.
    private func link(
        measured anchors: [UUID: TrailPlaceAnchor]
    ) throws -> (names: [String], digest: String) {
        var source = HikeLinkDocument.Source(hike: hike, route: route, distanceMeters: 2100, placeAnchors: anchors)
        source.date = Date(timeIntervalSince1970: 1_780_000_000)
        source.timeZone = .gmt
        let made = try HikeLinkDocument.make(from: source)
        let document = try #require(try JSONSerialization.jsonObject(with: made.data) as? [String: Any])
        let places = try #require(document["places"] as? [[String: Any]])
        return (places.compactMap { $0["name"] as? String }, made.digest)
    }

    /// Nothing is awaited between the place added and what is written, so its
    /// measuring cannot have landed: that takes the main actor.
    @Test("a place just added is written where the line meets it, before the screen has measured it")
    func placeStillBeingMeasured() async throws {
        mark("Summit", at: 18)
        mark("Hut", at: 9)
        await measured(1)
        mark("Trailhead", at: 1)
        #expect(listed() == ["Hut", "Summit", "Trailhead"], "listed last until it is measured")

        let file = GPXExport.xml(for: track())
        let archive = try names(inFileOf: HikeArchive(hike: hike, route: route, placeAnchors: anchors()).track)
        let early = try link(measured: anchors())

        await measured(2)
        #expect(listed() == ["Trailhead", "Hut", "Summit"])
        #expect(try GPXImport.track(in: file).places.map(\.name) == listed())
        #expect(archive == listed())
        #expect(early.names == listed())
        #expect(GPXExport.xml(for: track()) == file)
        #expect(try link(measured: anchors()).digest == early.digest, "so the hike keeps one link")
    }

    /// Anchors that are wrong, because only then does the order say whose were
    /// used: measuring hundreds of places along a long line takes seconds.
    @Test("a place the screen has measured is not measured again")
    func measuredPlacesAreTaken() throws {
        mark("Hut", at: 9)
        mark("Summit", at: 18)
        mark("Trailhead", at: 1)
        let places = hike.places
        let known = [
            places[0].id: TrailPlaceAnchor(distanceAlongRouteMeters: 2000, offRouteMeters: 0),
            places[1].id: TrailPlaceAnchor(distanceAlongRouteMeters: 1000, offRouteMeters: 0),
        ]

        let file = GPXExport.Track(hike: hike, route: route, placeAnchors: known)
        #expect(try names(inFileOf: file) == ["Trailhead", "Summit", "Hut"])
        #expect(try link(measured: known).names == ["Trailhead", "Summit", "Hut"])
    }

    /// The share sheet asks for the file long after the button was drawn.
    @Test("a file asked for after the hike was edited and deleted holds the line and places its button was drawn with")
    func hikeChangedBeforeTheFileIsAskedFor() throws {
        mark("Summit", at: 18)
        mark("Hut", at: 9)
        let drawn = track()
        let before = GPXExport.xml(for: drawn)

        hike.replaceRoute(with: route.reversed())
        mark("Trailhead", at: 1)
        context.delete(hike)
        try context.save()

        #expect(GPXExport.xml(for: drawn) == before)
        #expect(try names(inFileOf: drawn) == ["Hut", "Summit"])
    }

    /// Two places before the line's start tie along it, and keep the order they
    /// were marked in.
    @Test("places the screen has measured are written as it lists them, and give the digest they gave")
    func measuredPlaces() async throws {
        let marks: [(name: String, steps: Double)] = [("Summit", 18), ("Parking", -2), ("Bus Stop", -4), ("Hut", 9)]
        for (name, steps) in marks { mark(name, at: steps) }
        await measured(1)
        let screen = listed()
        #expect(screen == ["Parking", "Bus Stop", "Hut", "Summit"])

        #expect(try names(inFileOf: track()) == screen)
        let made = try link(measured: anchors())
        #expect(made.names == screen)
        // Written down, because another digest for a hike that has not changed
        // is a second link for every hike shared before.
        #expect(made.digest == "6b270ad667486c4fe281fa8420869c855dfc74f73579604b3ed3be6f38172eed")
    }
}
