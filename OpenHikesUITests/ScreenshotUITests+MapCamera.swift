//
//  ScreenshotUITests+MapCamera.swift
//  OpenHikesUITests
//
//  What the map says of its own camera: how far it is tilted, and how much
//  ground it shows.
//
//  MapKit describes its camera in the map element's accessibility value, as
//  JSON. Out of process that is the only place a pitch or a scale can be read
//  from.
//

import XCTest

/// The part of MapKit's description of a map that the frames read.
private struct MapCameraDescription: Decodable {
    struct Camera: Decodable {
        /// Degrees from straight down.
        let pitch: Double
    }

    /// The ground the whole view covers, under the sheet or the panel too.
    struct Region: Decodable {
        let latSpan: Double
        let lonSpan: Double
        let north: Double
        let south: Double
    }

    let camera: Camera
    let fullRegion: Region
}

extension ScreenshotUITests {
    /// One degree of latitude on the ground.
    private static let kilometersPerDegree = 111.32

    /// The map's tilt in degrees, or zero where the map does not say.
    @MainActor
    func mapPitch(in app: XCUIApplication) -> Double {
        settledMapCamera(in: app)?.camera.pitch ?? 0
    }

    /// The ground the open map shows, in square kilometres, or `nil` where the
    /// map does not say: the open map's share of the region the whole view
    /// covers, since the view runs on under the sheet or the panel.
    @MainActor
    func openMapGround(in app: XCUIApplication) -> Double? {
        guard let region = settledMapCamera(in: app)?.fullRegion else { return nil }
        let map = mapElement(in: app).frame
        let open = openMapArea(in: app)
        guard map.width > 0, map.height > 0 else { return nil }
        let latitude = (region.north + region.south) / 2 * .pi / 180
        let height = region.latSpan * Self.kilometersPerDegree * Double(open.height / map.height)
        let width = region.lonSpan * Self.kilometersPerDegree * cos(latitude) * Double(open.width / map.width)
        return width * height
    }

    /// How far down the window each of `latitudes` is drawn, or none where the
    /// map does not say what it covers.
    ///
    /// Only for a map lying flat and facing north, whose top and bottom edges
    /// are the region's north and south. Measured in Mercator's latitude, which
    /// is what the map draws evenly down the screen.
    @MainActor
    func screenY(ofLatitudes latitudes: [Double], in app: XCUIApplication) -> [CGFloat] {
        guard let region = settledMapCamera(in: app)?.fullRegion else { return [] }
        let map = mapElement(in: app).frame
        let top = Self.mercator(region.north)
        let bottom = Self.mercator(region.south)
        guard top > bottom else { return [] }
        return latitudes.map { map.minY + map.height * CGFloat((top - Self.mercator($0)) / (top - bottom)) }
    }

    private static func mercator(_ latitude: Double) -> Double {
        log(tan(.pi / 4 + latitude * .pi / 360))
    }

    /// The camera once it has stopped moving, which is the same description
    /// twice running: a zoom and a tilt ease to rest after the fingers lift.
    @MainActor
    private func settledMapCamera(in app: XCUIApplication) -> MapCameraDescription? {
        let map = mapElement(in: app)
        var last: String?
        var description: String?
        _ = waitUntil(timeout: UITestTimeout.navigation) {
            description = map.value as? String
            defer { last = description }
            return description != nil && description == last
        }
        guard let description else { return nil }
        return try? JSONDecoder().decode(MapCameraDescription.self, from: Data(description.utf8))
    }
}
