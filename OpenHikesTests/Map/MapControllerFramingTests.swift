//
//  MapControllerFramingTests.swift
//  OpenHikesTests
//
//  Framing the trail maker's line, which ``MapController/fitToRoute()`` cannot
//  do: it fits the selected hike's overlay.
//

import CoreLocation
import MapKit
@testable import OpenHikes
import RealModule
import Testing

@MainActor
@Suite("Map controller framing")
struct MapControllerFramingTests {
    private enum Ridge {
        static let west: Double = 12.8500
        static let east: Double = 12.8900
        static let south: Double = 47.6300
        static let north: Double = 47.6400
    }

    private static func coordinate(
        _ latitude: Double,
        _ longitude: Double
    ) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    private static func contains(
        _ region: MKCoordinateRegion,
        _ coordinate: CLLocationCoordinate2D
    ) -> Bool {
        abs(region.center.latitude - coordinate.latitude) <= region.span.latitudeDelta / 2
            && abs(region.center.longitude - coordinate.longitude) <= region.span.longitudeDelta / 2
    }

    /// Where the hiker is looking is where they are about to draw.
    @Test("an empty drawing moves nothing")
    func nothingDrawnFramesNothing() {
        let controller = MapController()
        controller.showDrawnLine([])
        #expect(controller.showRegionRequest == 0)
        #expect(controller.region == nil)
    }

    /// One coordinate has no extent, so its `MKMapRect` would frame nothing.
    @Test("a lone point is framed around itself")
    func onePointIsCentered() throws {
        let controller = MapController()
        let only = Self.coordinate(Ridge.south, Ridge.west)

        controller.showDrawnLine([only])

        let region = try #require(controller.region)
        #expect(controller.showRegionRequest == 1)
        #expect(region.center.latitude.isApproximatelyEqual(to: only.latitude, absoluteTolerance: 1e-6))
        #expect(region.center.longitude.isApproximatelyEqual(to: only.longitude, absoluteTolerance: 1e-6))
        #expect(region.span.latitudeDelta > 0)
    }

    @Test("every point of a drawn line is inside the frame")
    func theWholeLineIsFramed() throws {
        let controller = MapController()
        let line = [
            Self.coordinate(Ridge.south, Ridge.west),
            Self.coordinate(Ridge.north, Ridge.east),
            Self.coordinate(Ridge.south, Ridge.east),
        ]

        controller.showDrawnLine(line)

        let region = try #require(controller.region)
        for point in line {
            #expect(Self.contains(region, point), "the frame has to hold the whole drawing")
        }
    }

    /// So that a pin at either end is not half off the edge.
    @Test("the frame is wider than the line itself")
    func theFrameIsPadded() throws {
        let controller = MapController()
        let line = [
            Self.coordinate(Ridge.south, Ridge.west),
            Self.coordinate(Ridge.north, Ridge.east),
        ]

        controller.showDrawnLine(line)

        let region = try #require(controller.region)
        #expect(region.span.latitudeDelta > Ridge.north - Ridge.south)
        #expect(region.span.longitudeDelta > Ridge.east - Ridge.west)
    }
}
