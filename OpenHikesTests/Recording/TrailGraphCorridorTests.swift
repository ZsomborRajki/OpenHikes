//
//  TrailGraphCorridorTests.swift
//  OpenHikesTests
//
//  The corridor that gets a walking graph downloaded for ground a recording
//  never reported a fix from: a point in each region its lost stretches run
//  through. How the regions are walked is `TrailGraphCorridorWalkTests`.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import OpenHikesShared
import Testing

@Suite("Trail graph corridor")
struct TrailGraphCorridorTests {
    private let start = Date(timeIntervalSince1970: 1_750_000_000)

    private func point(
        _ latitude: Double,
        _ longitude: Double,
        at offset: TimeInterval
    ) -> RecordingPoint {
        RecordingPoint(
            latitude: latitude,
            longitude: longitude,
            timestamp: start.addingTimeInterval(offset),
            horizontalAccuracy: 8
        )
    }

    @Test("a densely recorded route contributes no corridor at all")
    func denseRouteHasNoCorridor() {
        let points = (0..<20).map { step in
            point(47.63 + Double(step) * 0.0005, 12.86, at: Double(step) * 10)
        }

        #expect(TrailGraphCorridor.coordinates(bridging: points).isEmpty)
    }

    @Test("an unobserved stretch names every region between its fixes, then the fixes' own")
    func gapNamesEveryRegionBetween() throws {
        let provider = SlippyRegionProvider()
        // Roughly 22 km due north, an hour of silence between them.
        let points = [
            point(47.6300, 12.8600, at: 0),
            point(47.8300, 12.8600, at: 3600),
        ]
        let first = try #require(provider.region(containing: points[0].coordinate))
        let last = try #require(provider.region(containing: points[1].coordinate))

        let corridor = TrailGraphCorridor.coordinates(bridging: points)

        // Every row between the fixes' own, northward, in the fixes' column,
        // and then the fixes' own: a fix that arrived with no signal fetched
        // nothing, and nothing else names what lies between.
        #expect(first.x == last.x)
        #expect(first.y - last.y > 1, "the fixture spans a region between its fixes")
        #expect(
            corridor.compactMap(provider.region(containing:))
                == (last.y + 1..<first.y).reversed().map { TrailGraphRegion(zoom: 12, x: first.x, y: $0) }
                + [first, last]
        )
    }

    /// The fixes either side of a 1.36 km gap are in the north-west and
    /// south-east of the four regions meeting at 0°, 0°, and the straight
    /// line between them runs through the south-west one: the ground the
    /// recording lost may be there, and nothing else names it.
    @Test("a short gap names the region it clips between its fixes, ahead of the fixes' own")
    func shortGapNamesTheRegionItClips() {
        let provider = SlippyRegionProvider()
        let points = [
            point(0.003, -0.007, at: 0),
            point(-0.004, 0.003, at: 3600),
        ]

        let corridor = TrailGraphCorridor.coordinates(bridging: points)

        #expect(
            corridor.compactMap(provider.region(containing:))
                == [
                    TrailGraphRegion(zoom: 12, x: 2047, y: 2048),
                    TrailGraphRegion(zoom: 12, x: 2047, y: 2047),
                    TrailGraphRegion(zoom: 12, x: 2048, y: 2048),
                ]
        )
    }

    /// The download is capped, and the fixes' regions are the ones the
    /// recording may have fetched already, as each fix arrived: what nothing
    /// else names goes first, for every stretch.
    @Test("every stretch's regions between its fixes come before any fix's own")
    func regionsBetweenComeBeforeTheFixes() throws {
        let provider = SlippyRegionProvider()
        // Two stretches of about ten kilometres due north, each with a row
        // between its fixes, and a recorded step between them.
        let points = [
            point(47.6300, 12.8600, at: 0),
            point(47.7200, 12.8600, at: 3600),
            point(47.7205, 12.8600, at: 3610),
            point(47.8300, 12.8600, at: 7200),
        ]
        let fixes = try points.map { point in try #require(provider.region(containing: point.coordinate)) }

        let regions = TrailGraphCorridor.coordinates(bridging: points).compactMap(provider.region(containing:))

        let between = regions.dropLast(4)
        #expect(between.count == 2, "a row between the fixes of each stretch")
        #expect(between.allSatisfy { !fixes.contains($0) })
        #expect(Array(regions.suffix(4)) == [fixes[0], fixes[1], fixes[2], fixes[3]])
    }

    @Test("a corrupt pair of fixes cannot produce an unbounded corridor")
    func absurdGapIsBounded() {
        let points = [
            point(-33.86, 151.20, at: 0),
            point(51.50, -0.12, at: 7200),
        ]

        let corridor = TrailGraphCorridor.coordinates(bridging: points)

        // Sydney to London is some seventeen thousand kilometres, which
        // crosses thousands of regions: the cap is the only thing deciding
        // how many are named between the two fixes, so it is asserted
        // exactly rather than as a bound a truncated or empty result would
        // also satisfy. The two fixes follow.
        #expect(corridor.count == TrailGraphCorridor.maximumRegionsPerGap + 2)
    }

    @Test("a deliberate pause contributes no corridor")
    func resumedLegIsNotBridged() {
        var resumed = point(47.7300, 12.8600, at: 3600)
        resumed.flags.insert(.resumed)

        #expect(
            TrailGraphCorridor
                .coordinates(bridging: [point(47.6300, 12.8600, at: 0), resumed])
                .isEmpty
        )
    }

    @Test("prefetch coordinates are deduplicated by region and capped")
    func prefetchCoordinatesAreCapped() {
        let provider = StubTrailGraphProvider(graph: .empty)
        // Far more distinct regions than the cap allows, in order.
        let corridor = (0..<40).map { step in
            CLLocationCoordinate2D(
                latitude: 47.63,
                longitude: 12.0 + Double(step) * 0.5
            )
        }

        let selected = provider.firstCoordinatePerRegion(
            in: corridor,
            limit: TrailGraphCorridor.maximumGapRegions
        )

        #expect(selected.count == TrailGraphCorridor.maximumGapRegions)
        let regions = selected.compactMap(provider.region(containing:))
        #expect(Set(regions).count == selected.count)
    }

    @Test("each region is named by its first coordinate, in the order first seen")
    func prefetchCoordinatesKeepTheFirstOfEachRegion() {
        let provider = StubTrailGraphProvider(graph: .empty)
        // The stub's regions are tenth-of-a-degree cells, so each pair below
        // shares one and the pairs do not share with each other.
        let east = CLLocationCoordinate2D(latitude: 47.63, longitude: 12.95)
        let eastAgain = CLLocationCoordinate2D(latitude: 47.64, longitude: 12.96)
        let west = CLLocationCoordinate2D(latitude: 47.63, longitude: 12.85)
        let westAgain = CLLocationCoordinate2D(latitude: 47.64, longitude: 12.86)
        // North of what Web Mercator can draw, so it is in no region at all.
        let offTheMap = CLLocationCoordinate2D(latitude: 89.9, longitude: 12.9)

        let selected = provider.firstCoordinatePerRegion(
            in: [offTheMap, east, west, eastAgain, offTheMap, westAgain],
            limit: TrailGraphCorridor.maximumGapRegions
        )

        #expect(selected.map(\.latitude) == [east.latitude, west.latitude])
        #expect(selected.map(\.longitude) == [east.longitude, west.longitude])
    }

    @Test("a region's neighbours surround it without repeating it")
    func neighboringRegionsSurroundTheOriginal() throws {
        let provider = SlippyRegionProvider()
        let here = CLLocationCoordinate2D(latitude: 47.63, longitude: 12.86)
        let origin = try #require(provider.region(containing: here))

        let neighbors = provider
            .neighboringRegionCoordinates(around: here)
            .compactMap(provider.region(containing:))

        #expect(neighbors.count == 8)
        #expect(!neighbors.contains(origin))
        #expect(Set(neighbors).count == 8)
        #expect(neighbors.allSatisfy { region in
            abs(region.x - origin.x) <= 1 && abs(region.y - origin.y) <= 1
        })
    }

    @Test("the top row has no neighbours above it")
    func polarRegionIsClamped() {
        let provider = SlippyRegionProvider()
        // Inside the topmost z12 row, which Web Mercator caps at ~85.05°N.
        let nearThePole = CLLocationCoordinate2D(
            latitude: (
                SlippyTileMath.lat(y: 0, z: SlippyRegionProvider.zoom)
                    + SlippyTileMath.lat(y: 1, z: SlippyRegionProvider.zoom)
            ) / 2,
            longitude: 0
        )

        let neighbors = provider
            .neighboringRegionCoordinates(around: nearThePole)
            .compactMap(provider.region(containing:))

        // Two rows instead of three: its own and the one below it.
        #expect(provider.region(containing: nearThePole)?.y == 0)
        #expect(neighbors.count == 5)
        #expect(Set(neighbors.map(\.y)) == [0, 1])
    }

    @Test("neighbours across the antimeridian wrap rather than disappear")
    func antimeridianNeighborsWrap() throws {
        let provider = SlippyRegionProvider()
        let here = CLLocationCoordinate2D(latitude: 0, longitude: 179.99)
        let origin = try #require(provider.region(containing: here))

        let neighbors = provider
            .neighboringRegionCoordinates(around: here)
            .compactMap(provider.region(containing:))

        #expect(neighbors.count == 8)
        #expect(neighbors.contains { $0.x == 0 })
        #expect(origin.x == (1 << origin.zoom) - 1)
    }

    @Test("an unrepresentable coordinate has no neighbours to prefetch")
    func unrepresentableCoordinateHasNoNeighbors() {
        let provider = StubTrailGraphProvider(graph: .empty)
        let nowhere = CLLocationCoordinate2D(latitude: .nan, longitude: .nan)

        #expect(provider.neighboringRegionCoordinates(around: nowhere).isEmpty)
    }
}

/// A provider whose only real behaviour is the z12 slippy-tile grid the app
/// actually uses, so the neighbour arithmetic is tested against the coordinate
/// system it ships with rather than against a stub's convenient one.
private struct SlippyRegionProvider: TrailGraphProviding {
    static let zoom = 12

    func region(
        containing coordinate: CLLocationCoordinate2D
    ) -> TrailGraphRegion? {
        guard Mercator.isRepresentable(
            latitude: coordinate.latitude,
            longitude: coordinate.longitude
        ) else { return nil }
        let indices = (
            x: SlippyTileMath.tileX(coordinate.longitude, z: Self.zoom),
            y: SlippyTileMath.tileY(coordinate.latitude, z: Self.zoom)
        )
        return TrailGraphRegion(zoom: Self.zoom, x: indices.x, y: indices.y)
    }

    // Only the region arithmetic is under test here; nothing fetches.
    func prefetch(around coordinate: CLLocationCoordinate2D) {
        // Deliberately inert.
    }

    func cachedGraph(
        covering coordinates: [CLLocationCoordinate2D]
    ) -> TrailGraph? { nil }

    func hasCompleteCachedGraph(
        covering coordinates: [CLLocationCoordinate2D]
    ) -> Bool { true }
}
