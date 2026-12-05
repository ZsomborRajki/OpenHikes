//
//  TrailGraphCorridorWalkTests.swift
//  OpenHikesTests
//
//  The regions of the trail graph's z12 grid a straight line runs through,
//  walked from the start's region to the end's: what a drawn leg's graph is
//  fetched over, and what a recording's lost stretch is bridged across.
//
//  The claim held still here is the one a sampled line could not keep: every
//  region the line enters is named, however briefly it is in it, and none it
//  does not enter.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesShared
import Testing

@Suite("Trail graph corridor's regions")
struct TrailGraphCorridorWalkTests {
    private static func at(_ latitude: Double, _ longitude: Double) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    private static func region(_ x: Int, _ y: Int) -> TrailGraphRegion {
        TrailGraphRegion(zoom: 12, x: x, y: y)
    }

    private static func region(containing coordinate: CLLocationCoordinate2D) -> TrailGraphRegion {
        TrailGraphRegion(containing: coordinate, zoom: 12)
    }

    /// Three of the four regions meeting on the equator at Greenwich, which
    /// is the corner of all four.
    private static let northWest = region(2047, 2047)
    private static let southWest = region(2047, 2048)
    private static let southEast = region(2048, 2048)

    /// 1.36 km from the north-west region to the south-east one, through the
    /// south-west one between t ≈ 0.43 and t ≈ 0.70.
    private static let cornerStart = at(0.003, -0.007)
    private static let cornerEnd = at(-0.004, 0.003)

    // MARK: Every region crossed

    @Test("a short leg names the region it clips between the two its ends are in")
    func clippedRegionIsNamed() {
        let regions = TrailGraphCorridor.regions(from: Self.cornerStart, to: Self.cornerEnd, limit: 24)

        #expect(regions == [Self.northWest, Self.southWest, Self.southEast])
    }

    @Test("the other way, it names the same regions the other way round")
    func reversedLegNamesTheReverse() {
        let regions = TrailGraphCorridor.regions(from: Self.cornerEnd, to: Self.cornerStart, limit: 24)

        #expect(regions == [Self.southEast, Self.southWest, Self.northWest])
    }

    @Test("the middle of each region between the ends, and nothing in the ends' own")
    func centersAreBetweenTheEnds() {
        let centers = TrailGraphCorridor.regionCenters(between: Self.cornerStart, and: Self.cornerEnd, limit: 24)

        #expect(centers.map(Self.region(containing:)) == [Self.southWest])
        #expect(centers.map(\.latitude) == [SlippyTileMath.center(z: 12, x: 2047, y: 2048).latitude])
        #expect(centers.map(\.longitude) == [SlippyTileMath.center(z: 12, x: 2047, y: 2048).longitude])
    }

    @Test("a leg inside one region names that region, and nothing between")
    func legInsideOneRegion() {
        let start = Self.at(47.6300, 12.8600)
        let end = Self.at(47.6310, 12.8620)

        #expect(TrailGraphCorridor.regions(from: start, to: end, limit: 24) == [Self.region(containing: start)])
        #expect(TrailGraphCorridor.regionCenters(between: start, and: end, limit: 24).isEmpty)
    }

    /// Lines at several latitudes and headings, each followed in fine steps
    /// to see which regions it is in along the way. Every step's region is
    /// named, the walk begins and ends in the ends' own, and goes from each
    /// region into one that touches it, never back.
    @Test("a line's regions are every one it is in along the way, each once, each beside the last")
    func everyRegionAlongTheLineIsNamed() {
        let lines = [
            (Self.cornerStart, Self.cornerEnd),
            // 20 km north-east over the Chiemgau, the longest leg drawn.
            (Self.at(47.6000, 12.8000), Self.at(47.7200, 13.0200)),
            // South-west down the Valais.
            (Self.at(46.1000, 7.9000), Self.at(45.9500, 7.6000)),
            // Almost due north, a hair east of a column's edge.
            (Self.at(46.0000, 7.7000), Self.at(46.1500, 7.7010)),
            // Shallow and east above the Arctic Circle, where a region is a
            // third as wide.
            (Self.at(69.5000, 18.8000), Self.at(69.5800, 19.3000)),
            // North-east across the antimeridian over Fiji.
            (Self.at(-17.9000, 179.9500), Self.at(-17.7000, -179.9000)),
        ]
        for (start, end) in lines {
            let regions = TrailGraphCorridor.regions(from: start, to: end, limit: 64)

            #expect(regions.first == Self.region(containing: start))
            #expect(regions.last == Self.region(containing: end))
            #expect(Set(regions).count == regions.count, "no region twice")
            for (previous, next) in zip(regions, regions.dropFirst()) {
                let columns = SlippyTileMath.wrap(next.x - previous.x + 1, to: 1 << 12) - 1
                #expect((-1...1).contains(columns) && (-1...1).contains(next.y - previous.y))
            }
            let visited = Self.regionsVisited(from: start, to: end, steps: 4000)
            #expect(visited.subtracting(regions).isEmpty, "every region the line is in is named")
        }
    }

    /// The regions of `steps` points spread evenly along the line in Web
    /// Mercator, the short way round.
    private static func regionsVisited(
        from start: CLLocationCoordinate2D,
        to end: CLLocationCoordinate2D,
        steps: Int
    ) -> Set<TrailGraphRegion> {
        let startX = Mercator.unitX(longitude: start.longitude)
        let startY = Mercator.unitY(latitude: start.latitude)
        let deltaX = Mercator.unitXOffset(from: startX, to: Mercator.unitX(longitude: end.longitude))
        let deltaY = Mercator.unitY(latitude: end.latitude) - startY
        return Set((0..<steps).map { step in
            let fraction = (Double(step) + 0.5) / Double(steps)
            let point = CLLocationCoordinate2D(
                latitude: Mercator.latitude(unitY: startY + deltaY * fraction),
                longitude: Mercator.longitude(unitX: Mercator.wrappedUnitX(startX + deltaX * fraction))
            )
            return region(containing: point)
        })
    }

    // MARK: Edges

    /// The equator is the edge between rows 2047 and 2048, and a point on it
    /// is in the row south of it, as a provider places it.
    @Test("a leg along a row's edge names the row its points are in, and none across it")
    func legAlongARowEdge() {
        let eastward = TrailGraphCorridor.regions(from: Self.at(0, -0.1), to: Self.at(0, 0.1), limit: 24)
        let westward = TrailGraphCorridor.regions(from: Self.at(0, 0.1), to: Self.at(0, -0.1), limit: 24)

        #expect(eastward == [2046, 2047, 2048, 2049].map { Self.region($0, 2048) })
        #expect(westward == eastward.reversed())
    }

    /// Greenwich is the edge between columns 2047 and 2048, and a point on it
    /// is in the column east of it.
    @Test("a leg along a column's edge names the column its points are in, and none across it")
    func legAlongAColumnEdge() {
        let southward = TrailGraphCorridor.regions(from: Self.at(0.1, 0), to: Self.at(-0.1, 0), limit: 24)
        let northward = TrailGraphCorridor.regions(from: Self.at(-0.1, 0), to: Self.at(0.1, 0), limit: 24)

        #expect(southward == [2046, 2047, 2048, 2049].map { Self.region(2048, $0) })
        #expect(northward == southward.reversed())
    }

    // MARK: The antimeridian

    @Test("a leg across the antimeridian goes the short way round")
    func antimeridianIsCrossedTheShortWay() {
        let westToEast = TrailGraphCorridor.regions(from: Self.at(0, 179.98), to: Self.at(0, -179.98), limit: 24)
        let eastToWest = TrailGraphCorridor.regions(from: Self.at(0, -179.98), to: Self.at(0, 179.98), limit: 24)

        #expect(westToEast == [Self.region(4095, 2048), Self.region(0, 2048)])
        #expect(eastToWest == [Self.region(0, 2048), Self.region(4095, 2048)])
    }

    // MARK: Bounds

    @Test("the walk stops at its limit, keeping the regions nearest the start")
    func walkStopsAtItsLimit() {
        #expect(
            TrailGraphCorridor.regions(from: Self.cornerStart, to: Self.cornerEnd, limit: 2)
                == [Self.northWest, Self.southWest]
        )
        #expect(TrailGraphCorridor.regions(from: Self.cornerStart, to: Self.cornerEnd, limit: 0).isEmpty)
        // Sydney to London, which crosses thousands of regions.
        let sydney = Self.at(-33.86, 151.20)
        #expect(TrailGraphCorridor.regions(from: sydney, to: Self.at(51.50, -0.12), limit: 24).count == 24)
        #expect(TrailGraphCorridor.regionCenters(between: sydney, and: Self.at(51.50, -0.12), limit: 24).count == 24)
    }

    /// What a drawn leg is asked before it is routed, counting the ends'
    /// own regions as the provider's cap does.
    @Test("a line runs through more regions than a limit only once its regions, its ends' counted, are past it")
    func moreRegionsThanALimitCountsTheEnds() {
        // The corner leg runs through three regions, one between its ends.
        #expect(!TrailGraphCorridor.runsThroughMoreRegions(than: 3, from: Self.cornerStart, to: Self.cornerEnd))
        #expect(TrailGraphCorridor.runsThroughMoreRegions(than: 2, from: Self.cornerStart, to: Self.cornerEnd))
        // A leg inside one region.
        let start = Self.at(47.6300, 12.8600)
        #expect(!TrailGraphCorridor.runsThroughMoreRegions(than: 1, from: start, to: Self.at(47.6310, 12.8620)))
        // Sydney to London, which crosses thousands of regions.
        let sydney = Self.at(-33.86, 151.20)
        #expect(TrailGraphCorridor.runsThroughMoreRegions(than: 24, from: sydney, to: Self.at(51.50, -0.12)))
    }

    @Test("a coordinate that names no place names no region")
    func invalidCoordinateNamesNothing() {
        let nowhere = Self.at(.nan, .nan)

        #expect(TrailGraphCorridor.regions(from: nowhere, to: Self.cornerEnd, limit: 24).isEmpty)
        #expect(TrailGraphCorridor.regions(from: Self.cornerStart, to: Self.at(91, 0), limit: 24).isEmpty)
        #expect(TrailGraphCorridor.regionCenters(between: Self.cornerStart, and: nowhere, limit: 24).isEmpty)
    }
}
