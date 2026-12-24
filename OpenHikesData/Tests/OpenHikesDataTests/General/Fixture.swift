//
//  Fixture.swift
//  OpenHikesDataTests
//
//  The routes and the in-memory store the suites share. The app's tests have
//  a `Fixture` of their own, with the same four routes.
//

import CoreLocation
import Foundation
import OpenHikesData
import SwiftData

enum Fixture {
    // swiftlint:disable no_magic_numbers
    /// Six points due north near Cupertino, one a minute, climbing and
    /// dipping twice.
    nonisolated static let ridgeRoute: [RouteCoordinate] = [
        ridgePoint(latitude: 37.3300, elevation: 100, minute: 0),
        ridgePoint(latitude: 37.3320, elevation: 150, minute: 1),
        ridgePoint(latitude: 37.3340, elevation: 220, minute: 2),
        ridgePoint(latitude: 37.3360, elevation: 180, minute: 3),
        ridgePoint(latitude: 37.3380, elevation: 260, minute: 4),
        ridgePoint(latitude: 37.3400, elevation: 240, minute: 5),
    ]

    /// A loop of about 500 m radius whose last point repeats its first, where
    /// a fix by the junction matches both ends.
    nonisolated static let loopRoute: [RouteCoordinate] = {
        let latitude = 47.6300
        let radius = 0.0045
        let points = (0..<36).map { step in
            let angle = Double(step) / 36 * 2 * .pi
            return RouteCoordinate(
                latitude: latitude + radius * cos(angle),
                longitude: 12.8600 + radius * sin(angle) / cos(latitude * .pi / 180),
                elevation: 600 + 40 * sin(angle * 2)
            )
        }
        return points + [points[0]]
    }()

    /// Twenty points out and the same way back. The return leg stands under a
    /// metre to the side: were the two identical, the earlier would win by
    /// iteration order and a tie would never be broken.
    nonisolated static let outAndBackRoute: [RouteCoordinate] = {
        let outbound = (0..<20).map { step in
            RouteCoordinate(
                latitude: 47.6300 + Double(step) * 0.0005,
                longitude: 12.8600,
                elevation: 600 + Double(step) * 8
            )
        }
        let returning = outbound.dropLast().reversed().map { point in
            RouteCoordinate(latitude: point.latitude, longitude: point.longitude + 1e-5, elevation: point.elevation)
        }
        return outbound + returning
    }()

    /// A walk of about 10 km in Fiji that steps across ±180°.
    nonisolated static let antimeridianRoute: [CLLocationCoordinate2D] = [
        CLLocationCoordinate2D(latitude: -17.70, longitude: 179.95),
        CLLocationCoordinate2D(latitude: -17.71, longitude: -179.95),
    ]

    nonisolated private static func ridgePoint(latitude: Double, elevation: Double, minute: Double) -> RouteCoordinate {
        RouteCoordinate(
            latitude: latitude,
            longitude: -122.0300,
            elevation: elevation,
            timestamp: Date(timeIntervalSince1970: 1_750_000_000 + minute * 60)
        )
    }

    /// So many metres north and east of 47° N 12° E.
    static func point(north: Double, east: Double = 0) -> CLLocationCoordinate2D {
        let metersPerDegree = 111_320.0
        return CLLocationCoordinate2D(
            latitude: 47 + north / metersPerDegree,
            longitude: 12 + east / (metersPerDegree * cos(47 * Double.pi / 180))
        )
    }
    // swiftlint:enable no_magic_numbers

    /// Points along the equator at `longitudes`, the ones named in `resumed`
    /// arriving after a pause.
    static func equatorRoute(
        _ longitudes: [Double],
        resumingAt resumed: Set<Int>,
        elevations: [Double?] = []
    ) -> [RouteCoordinate] {
        longitudes.enumerated().map { index, longitude in
            RouteCoordinate(
                latitude: 0,
                longitude: longitude,
                elevation: elevations.isEmpty ? nil : elevations[index],
                boundary: resumed.contains(index) ? .paused : nil
            )
        }
    }

    /// A hike along ``ridgeRoute``. `configure` runs after the insert, because
    /// ``Hike``'s device-local passthroughs do nothing on a row with no
    /// context.
    static func hike(in context: ModelContext, configure: (Hike) -> Void = { _ in /* no-op */ }) -> Hike {
        let hike = Hike(
            title: "Ridge Loop",
            distanceMeters: RouteProfile(route: ridgeRoute).distances.last ?? 0,
            route: ridgeRoute
        )
        context.insert(hike)
        configure(hike)
        return hike
    }

    /// A context over a store of its own, in memory and never mirrored.
    static func modelContext() throws -> ModelContext {
        let schema = Schema(OpenHikesSchema.models)
        return ModelContext(
            try ModelContainer(
                for: schema,
                configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
            )
        )
    }
}
