//
//  TrailDraftSaveTests.swift
//  OpenHikesTests
//
//  What a drawn trail becomes: an ordinary ``Hike``, which everything that takes
//  an imported one takes with nothing added to it. Of the refusals, one says
//  the drawing is not a trail yet and the other that the disk refused, and only
//  the second leaves a drawing worth keeping.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import RealModule
import SwiftData
import Testing

@MainActor
@Suite("Trail draft save")
struct TrailDraftSaveTests {
    private enum Line {
        static let longitude: Double = 12.86
        static let south: Double = 47.6300
        static let north: Double = 47.6340
    }

    private static func draft(_ latitudes: [Double]) -> TrailDraft {
        let draft = TrailDraft()
        for latitude in latitudes {
            draft.append(CLLocationCoordinate2D(latitude: latitude, longitude: Line.longitude))
        }
        return draft
    }

    private func context() throws -> ModelContext {
        try Fixture.modelContext()
    }

    private enum Heights {
        static let bottom: Double = 600
        static let top: Double = 900
        static let climb: [Double] = [bottom, top]
        static let gained: Double = 300
        /// Far enough to make a third point somewhere else.
        static let step: Double = 0.004
    }

    /// Heights read for exactly `draft`'s line. How they are asked for is
    /// ``TrailDraftElevationTests``' subject.
    private static func heights(
        for draft: TrailDraft,
        of meters: [Double]
    ) -> RouteHeightSamples {
        let route = draft.routeCoordinates
        return RouteHeightSamples(
            routePointCount: route.count,
            indexes: Array(route.indices),
            coordinates: route,
            heights: meters
        )
    }

    // MARK: The places

    @Test("a drawn trail's places are saved with it")
    func savesThePlaces() throws {
        let context = try context()
        let draft = Self.draft([Line.south, Line.north])
        draft.addPlaces([
            TrailPlace(
                latitude: (Line.south + Line.north) / 2,
                longitude: Line.longitude,
                name: "Spring",
                symbol: .water,
                note: "Runs all summer"
            ),
        ])

        let hike = try #require(
            TrailDraftSave.hike(from: draft, named: "Ridge", into: context).hike
        )

        #expect(hike.trailPoints?.count == 1)
        let point = try #require(hike.trailPoints?.first)
        #expect(point.hikeID == hike.id)
        #expect(point.name == "Spring")
        #expect(point.symbolID == TrailPlaceSymbol.water.rawValue)
        #expect(point.note == "Runs all summer")
        #expect(hike.orderedPlaces.map(\.place.name) == ["Spring"])
    }

    /// The drawing keeps them all, because a refused save has to leave it
    /// exactly as it was.
    @Test("a save keeps only the places on the line")
    func savesOnlyThePlacesOnTheLine() throws {
        let context = try context()
        let draft = Self.draft([Line.south, Line.north])
        draft.addPlaces([
            TrailPlace(latitude: Line.south + 0.001, longitude: Line.longitude, name: "Spring"),
            // About 750 m east of the line: found by the search, not walked past.
            TrailPlace(latitude: Line.north, longitude: Line.longitude + 0.01, name: "Summit"),
        ])

        let hike = try #require(
            TrailDraftSave.hike(from: draft, named: "Ridge", into: context).hike
        )

        #expect(hike.trailPoints?.map(\.name) == ["Spring"])
        #expect(draft.places.map(\.name) == ["Spring", "Summit"])
    }

    /// The switch hides the places rather than removing them, so the drawing
    /// still holds them.
    @Test("a save with the places switched off attaches none of them")
    func savesNoPlacesWhenSwitchedOff() throws {
        let context = try context()
        let draft = Self.draft([Line.south, Line.north])
        draft.addPlaces([
            TrailPlace(latitude: Line.south + 0.001, longitude: Line.longitude, name: "Spring"),
        ])

        let hike = try #require(
            TrailDraftSave.hike(from: draft, named: "Ridge", into: context, keepingPlaces: false).hike
        )

        #expect(hike.places.isEmpty)
        #expect(try context.fetchCount(FetchDescriptor<TrailPoint>()) == 0)
        #expect(draft.places.map(\.name) == ["Spring"])
    }

    @Test("a place is not a point of the saved route")
    func placesAreNotRoutePoints() throws {
        let context = try context()
        let draft = Self.draft([Line.south, Line.north])
        let before = draft.distanceMeters
        draft.addPlaces([TrailPlace(latitude: Line.south, longitude: Line.longitude + 0.01)])

        let hike = try #require(
            TrailDraftSave.hike(from: draft, named: "Ridge", into: context).hike
        )

        #expect(hike.route.count == 2)
        #expect(hike.distanceMeters == before)
    }

    @Test("a place does not make a one-point drawing saveable")
    func placesDoNotSatisfyTheFloor() throws {
        let context = try context()
        let draft = Self.draft([Line.south])
        draft.addPlaces([TrailPlace(latitude: Line.north, longitude: Line.longitude)])

        let outcome = TrailDraftSave.hike(from: draft, named: "Ridge", into: context)

        #expect(outcome.hike == nil)
        if case .refused(let refusal) = outcome {
            #expect(refusal == .notSaved)
        }
    }

    @Test("a drawn trail is saved as an ordinary hike")
    func savesAnOrdinaryHike() throws {
        let context = try context()
        let draft = Self.draft([Line.south, Line.north])
        let madeOn = Date(timeIntervalSince1970: 1_750_000_000)

        let outcome = TrailDraftSave.hike(
            from: draft,
            named: "Ridge Loop",
            into: context,
            madeOn: madeOn
        )
        let hike = try #require(outcome.hike)

        #expect(hike.title == "Ridge Loop")
        #expect(hike.route.count == 2)
        #expect(hike.date == madeOn)
        #expect(hike.distanceMeters.isApproximatelyEqual(to: draft.distanceMeters, absoluteTolerance: 0.001))
        // Drawable and walkable the moment it lands.
        #expect(!hike.isRecording)
        #expect(hike.rawRoute.isEmpty)
        #expect(hike.tintHex.hasPrefix("#"))
        #expect(try context.fetch(FetchDescriptor<Hike>()).count == 1)
    }

    @Test("the saved route is the points, with nothing added to them")
    func routeCarriesOnlyThePoints() throws {
        let context = try context()
        let draft = Self.draft([Line.south, Line.north])

        let hike = try #require(TrailDraftSave.hike(from: draft, named: "", into: context).hike)

        #expect(hike.route.map(\.latitude) == [Line.south, Line.north])
        #expect(hike.route.allSatisfy { $0.elevation == nil })
        #expect(hike.route.allSatisfy { $0.timestamp == nil })
    }

    /// Three spaces rather than an empty string, because the alert hands over
    /// whatever was in the field.
    @Test("an unnamed trail is named after the day it was drawn")
    func unnamedTrailTakesTheDate() throws {
        let context = try context()
        let madeOn = Date(timeIntervalSince1970: 1_750_000_000)
        let draft = Self.draft([Line.south, Line.north])

        let hike = try #require(
            TrailDraftSave.hike(from: draft, named: "   ", into: context, madeOn: madeOn).hike
        )

        #expect(!hike.title.isEmpty, "two unnamed trails have to be tellable apart")
        #expect(hike.title == HikeTitle.drawn(name: "   ", madeOn: madeOn))
    }

    @Test("a name longer than a title is bounded on the way in")
    func longNameIsBounded() throws {
        let context = try context()
        let draft = Self.draft([Line.south, Line.north])
        let typed = String(repeating: "a", count: HikeTitle.maximumCharacters + 40)

        let hike = try #require(
            TrailDraftSave.hike(from: draft, named: typed, into: context).hike
        )

        #expect(hike.title.count == HikeTitle.maximumCharacters)
        #expect(hike.title.utf8.count <= HikeTitle.maximumUTF8Bytes)
    }

    @Test("one point is refused, and nothing is written")
    func onePointIsRefused() throws {
        let context = try context()
        let draft = Self.draft([Line.south])

        guard case .refused(let refusal) = TrailDraftSave.hike(
            from: draft,
            named: "Ridge",
            into: context
        ) else {
            Issue.record("a single point should not become a hike")
            return
        }
        #expect(refusal == .notSaved)
        #expect(try context.fetch(FetchDescriptor<Hike>()).isEmpty)
    }

    @Test("an empty draft is refused, and nothing is written")
    func emptyDraftIsRefused() throws {
        let context = try context()

        guard case .refused(let refusal) = TrailDraftSave.hike(
            from: TrailDraft(),
            named: "",
            into: context
        ) else {
            Issue.record("an empty draft should not become a hike")
            return
        }
        #expect(refusal == .notSaved)
        #expect(try context.fetch(FetchDescriptor<Hike>()).isEmpty)
    }

    /// A pending insert left behind would put the hike on the list at the next
    /// save.
    @Test("a store that refuses leaves no row behind")
    func refusedSaveLeavesNothing() throws {
        let context = try context()
        let draft = Self.draft([Line.south, Line.north])

        struct Refused: Error {}
        let outcome = TrailDraftSave.hike(from: draft, named: "Ridge", into: context) { _ in
            throw Refused()
        }

        guard case .refused(let refusal) = outcome else {
            Issue.record("a refused commit should not produce a hike")
            return
        }
        #expect(refusal == .notSaved)
        try context.save()
        #expect(try context.fetch(FetchDescriptor<Hike>()).isEmpty)
    }

    // MARK: The heights

    @Test("the heights are saved on the line")
    func savesTheHeights() throws {
        let context = try context()
        let draft = Self.draft([Line.south, Line.north])

        let hike = try #require(
            TrailDraftSave.hike(
                from: draft,
                named: "Ridge",
                into: context,
                heights: Self.heights(for: draft, of: Heights.climb)
            ).hike
        )

        #expect(hike.route.compactMap(\.elevation) == Heights.climb)
    }

    /// A leg that snapped while the name alert was open lengthens the route, and
    /// a height read on a summit would be written on to a point in a valley.
    @Test("heights read for another line are not saved")
    func refusesHeightsForAnotherLine() throws {
        let context = try context()
        let drawn = Self.draft([Line.south, Line.north])
        let elsewhere = Self.draft([Line.south, Line.north, Line.north + Heights.step])

        let hike = try #require(
            TrailDraftSave.hike(
                from: drawn,
                named: "Ridge",
                into: context,
                heights: Self.heights(for: elsewhere, of: Heights.climb + [Heights.top])
            ).hike
        )

        #expect(hike.route.allSatisfy { $0.elevation == nil })
    }

    /// Every snapped trail longer than one question's two hundred points is
    /// read at only some of them. ``RouteSteepness`` closes its window at a
    /// point with no height, so heights on those alone would lose the line its
    /// colors.
    @Test("heights read at some of the points are saved on all of them")
    func savesHeightsOnEveryPoint() throws {
        let context = try context()
        // Five stops evenly spaced along the line, read at the first, the
        // middle and the last: up to the top and back down.
        let draft = Self.draft((0...4).map { Line.south + Double($0) * (Line.north - Line.south) / 4 })
        let route = draft.routeCoordinates
        try #require(route.count == 5, "precondition: a freehand line is its stops")
        let heights = RouteHeightSamples(
            routePointCount: route.count,
            indexes: [0, 2, 4],
            coordinates: [route[0], route[2], route[4]],
            heights: [Heights.bottom, Heights.top, Heights.bottom]
        )

        let hike = try #require(
            TrailDraftSave.hike(from: draft, named: "Ridge", into: context, heights: heights).hike
        )

        let halfway = (Heights.bottom + Heights.top) / 2
        let expected = [Heights.bottom, halfway, Heights.top, halfway, Heights.bottom]
        #expect(hike.route.count == expected.count)
        for (point, wanted) in zip(hike.route, expected) {
            let height = try #require(point.elevation, "every point has a height")
            #expect(height.isApproximatelyEqual(to: wanted, absoluteTolerance: 0.01))
        }
        let profile = RouteProfile(route: hike.route).elevation
        let gained = try #require(profile.gainMeters)
        let lost = try #require(profile.lossMeters)
        #expect(gained.isApproximatelyEqual(to: Heights.gained, absoluteTolerance: 0.01))
        #expect(lost.isApproximatelyEqual(to: Heights.gained, absoluteTolerance: 0.01), "and all the way back down")
    }

    /// ``HikeDetailPreparation`` is behind both the hike's own screen and a
    /// published listing's.
    @Test("a saved drawn trail prepares into a profile and a climb")
    func preparesIntoAProfile() async throws {
        let context = try context()
        let draft = Self.draft([Line.south, Line.north])

        let hike = try #require(
            TrailDraftSave.hike(
                from: draft,
                named: "Ridge",
                into: context,
                heights: Self.heights(for: draft, of: Heights.climb)
            ).hike
        )
        let prepared = try await HikeDetailPreparation.prepare(
            route: hike.route,
            distanceMeters: hike.distanceMeters
        )

        #expect(prepared.profile.samples.count > 1, "a chart is drawn from more than one sample")
        #expect(prepared.profile.elevation.gainMeters == Heights.gained)
        #expect(prepared.figures.headline.contains { $0.label == "Elevation Gain" })
    }

    /// Clearing it is the screen's move, and only after a success.
    @Test("saving does not empty the draft")
    func savingLeavesTheDraftAlone() throws {
        let context = try context()
        let draft = Self.draft([Line.south, Line.north])

        _ = TrailDraftSave.hike(from: draft, named: "Ridge", into: context)

        #expect(draft.waypoints.count == 2)
    }
}
