//
//  TrailDraftShadingTests.swift
//  OpenHikesTests
//
//  The trail being drawn, coloured by difficulty and by steepness: what is
//  measured, when the maker's *Color By* section is offered, and that an
//  answer about a line that has since moved is never drawn over the new one.
//
//  The grades are measured against the bundled trail-tag fixture, as
//  `RouteShadingTests` measures a saved hike's, so the maker and the hike it
//  saves are coloured from one answer about the same ground. How the map
//  draws them is `MapCoordinatorTests+TrailDraftShading.swift`.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import Testing

@MainActor
@Suite("Trail draft shading")
struct TrailDraftShadingTests {
    private enum Line {
        static let longitude: Double = 12.86
        static let south: Double = 47.6300
        static let north: Double = 47.6400
        /// About 1.1 km apart, so 135 metres between them is a 12% grade:
        /// the scale's second step.
        static let low: Double = 600
        static let high: Double = 735
    }

    private static func straightDraft() -> TrailDraft {
        let draft = TrailDraft()
        draft.append(CLLocationCoordinate2D(latitude: Line.south, longitude: Line.longitude))
        draft.append(CLLocationCoordinate2D(latitude: Line.north, longitude: Line.longitude))
        return draft
    }

    /// Heights read at every point of `draft`'s line, as the maker's
    /// elevation source would hand them over.
    private static func heights(for draft: TrailDraft, _ meters: [Double]) -> RouteHeightSamples {
        let route = draft.routeCoordinates
        return RouteHeightSamples(
            routePointCount: route.count,
            indexes: Array(route.indices),
            coordinates: route,
            heights: meters
        )
    }

    /// A draft drawn point by point along the fixture GPX, which is the
    /// geometry the fixture graph was tagged on.
    private static func fixtureDraft() throws -> TrailDraft {
        let url = try #require(
            Bundle.main.url(forResource: UITestTrailTagFixture.gpxName, withExtension: "gpx"),
            "the app bundle should carry the GPX fixture UI tests import"
        )
        let draft = TrailDraft()
        for point in try GPXImport.load(from: url).route {
            draft.append(point.clCoordinate)
        }
        return draft
    }

    @Test("heights colour a hiking line by steepness, and offer Elevation")
    func heightsColorByElevation() async {
        let draft = Self.straightDraft()
        let shading = TrailDraftShading(draft: draft, provider: nil)

        shading.heightsDidLand(Self.heights(for: draft, [Line.low, Line.high]))
        await shading.measurement?.value

        #expect(shading.stretches(for: .elevation).map(\.shade) == [.easy])
        #expect(shading.stretches(for: .difficulty).isEmpty)
        #expect(shading.stretches(for: .off).isEmpty)
        #expect(shading.offered == [.elevation])
    }

    @Test("a line along graded paths is coloured by difficulty from the cached graph")
    func gradedPathsColorByDifficulty() async throws {
        let draft = try Self.fixtureDraft()
        let provider = try #require(BundledTrailGraphProvider(fixtureName: UITestTrailTagFixture.trailGraphName))
        let shading = TrailDraftShading(draft: draft, provider: provider)

        shading.drawingDidChange()
        await shading.measurement?.value

        #expect(!shading.stretches(for: .difficulty).isEmpty)
        #expect(shading.offered == [.difficulty])
    }

    /// Every leg landing asks again, and a line still being drawn is not
    /// worth an Overpass request — see `HikeTrailAnalysis.difficultyRuns`.
    @Test("grading the drawn line never downloads the trail graph")
    func gradingNeverDownloads() async {
        let provider = ScriptedTrailGraph()
        let shading = TrailDraftShading(draft: Self.straightDraft(), provider: provider)

        shading.drawingDidChange()
        await shading.measurement?.value

        #expect(provider.asked.isEmpty)
        #expect(shading.stretches(for: .difficulty).isEmpty)
        #expect(shading.offered.isEmpty)
    }

    /// One leg Overpass refused, or Apple's directions took off the straight
    /// line between its ends, must not leave the rest of the line ungraded.
    @Test("a line only partly in the cached graph is graded where it is, without downloading")
    func partlyCachedLineIsGraded() async throws {
        let draft = try Self.fixtureDraft()
        let start = try #require(draft.routeCoordinates.first).clCoordinate
        let region = TrailGraphRegion(containing: start, zoom: TrailGraphSquareGrid.regionZoom)
        let bundled = try #require(BundledTrailGraphProvider(fixtureName: UITestTrailTagFixture.trailGraphName))
        let graph = try #require(bundled.cachedGraph(covering: []))
        let provider = ScriptedTrailGraph(graphs: [region: graph])
        try await provider.prefetch(around: start)
        let crossed = TrailGraphCorridor.coordinates(along: draft.routeCoordinates, for: provider)
        try #require(crossed.count > 1, "the line runs on into a region that is not kept")
        let shading = TrailDraftShading(draft: draft, provider: provider)

        shading.drawingDidChange()
        await shading.measurement?.value

        #expect(!shading.stretches(for: .difficulty).isEmpty)
        #expect(provider.asked == [region], "only what was fetched before the line was graded")
    }

    /// The dashes are the maker's warning that a leg is a placeholder, and a
    /// grade along it is the grade of ground nobody will walk.
    @Test("a leg drawn dashed is not coloured by steepness, and the legs after it are")
    func degradedLegsAreNotColored() async throws {
        let draft = TrailDraft()
        let step = (Line.north - Line.south) / 3
        let latitudes = (0...3).map { Line.south + Double($0) * step }
        for latitude in latitudes {
            draft.append(CLLocationCoordinate2D(latitude: latitude, longitude: Line.longitude))
        }
        let ends = draft.legs.map(\.ends)
        draft.beginRouting(ends)
        draft.apply(.straight(along: ends[0], .unmapped(.noPathBetween)), to: ends[0])
        for leg in ends.dropFirst() {
            draft.apply(.straight(along: leg, .snapped), to: leg)
        }
        let shading = TrailDraftShading(draft: draft, provider: nil)
        let rise = (Line.high - Line.low) / 3

        shading.heightsDidLand(Self.heights(for: draft, (0...3).map { Line.low + Double($0) * rise }))
        try await #require(shading.measurement).value

        let colored = shading.stretches(for: .elevation).flatMap(\.coordinates)
        #expect(!colored.isEmpty, "the snapped legs are still coloured")
        #expect(colored.allSatisfy { $0.latitude >= latitudes[1] }, "nothing on the dashed leg is")
    }

    /// The colours go with the line, but the section stays: otherwise it
    /// would hide and come back with every point put down.
    @Test("a moved line drops its colours and keeps the offer, until the drawing is cleared")
    func movingKeepsTheOfferAndClearingDropsIt() async {
        let draft = Self.straightDraft()
        let shading = TrailDraftShading(draft: draft, provider: nil)
        shading.heightsDidLand(Self.heights(for: draft, [Line.low, Line.high]))
        await shading.measurement?.value
        let measured = shading.revision

        shading.drawingDidChange()

        #expect(shading.stretches(for: .elevation).isEmpty)
        #expect(shading.revision != measured, "the map has to be told the colours went")
        #expect(shading.offered == [.elevation])

        shading.clear()

        #expect(shading.offered.isEmpty)
    }

    @Test("an answer about a line that has since moved is dropped")
    func staleAnswersAreDropped() async throws {
        let draft = Self.straightDraft()
        let shading = TrailDraftShading(draft: draft, provider: nil)
        shading.heightsDidLand(Self.heights(for: draft, [Line.low, Line.high]))
        let stale = try #require(shading.measurement)

        draft.append(CLLocationCoordinate2D(latitude: Line.north + 0.01, longitude: Line.longitude))
        shading.drawingDidChange()
        await stale.value

        #expect(shading.stretches(for: .elevation).isEmpty)
        #expect(shading.offered.isEmpty)
    }

    @Test("heights read for another line colour nothing")
    func heightsForAnotherLineAreRefused() {
        let draft = Self.straightDraft()
        let shading = TrailDraftShading(draft: draft, provider: nil)
        let samples = Self.heights(for: draft, [Line.low, Line.high])

        draft.append(CLLocationCoordinate2D(latitude: Line.north + 0.01, longitude: Line.longitude))
        shading.heightsDidLand(samples)

        #expect(shading.measurement == nil)
    }

    /// Apple's directions run along roads, where neither a SAC grade nor the
    /// grade of a footpath is what a line is read for.
    @Test("a line drawn for another travel mode is not coloured")
    func otherTravelModesAreNotColored() throws {
        let draft = Self.straightDraft()
        draft.setTravelMode(.walking)
        let provider = try #require(BundledTrailGraphProvider(fixtureName: UITestTrailTagFixture.trailGraphName))
        let shading = TrailDraftShading(draft: draft, provider: provider)

        shading.drawingDidChange()
        shading.heightsDidLand(Self.heights(for: draft, [Line.low, Line.high]))

        #expect(shading.measurement == nil)
    }
}
