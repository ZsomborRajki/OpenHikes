//
//  LibraryFootprint.swift
//  OpenHikes
//
//  Where a stretch of ground lies, as the box around it: enough for
//  ``LibraryTotals`` to tell a clocked hike that could have been over a walk's
//  ground from one that only shares its hours.
//
//  A box, because the sweep keeps one per hike and per walk. It answers "could
//  be the same ground", never "is": two trails in one valley share one. What it
//  rules out is a friend's file from another trail, imported for the same
//  afternoon.
//
//  The longitudes are bounded twice in one pass, from -180° to 180° and from 0°
//  to 360°, in which a line across the antimeridian is narrow. The narrower of
//  the two arcs is kept.
//

import Algorithms
import CoreLocation
import Foundation
import OpenHikesData

nonisolated struct LibraryFootprint: Equatable, Sendable {
    let southLat: Double
    let northLat: Double
    /// West edge, in [-180, 180).
    let westLon: Double
    /// Degrees east from ``westLon`` to the east edge, from 0 to 360.
    let lonSpan: Double

    init(southLat: Double, northLat: Double, westLon: Double, lonSpan: Double) {
        self.southLat = southLat
        self.northLat = northLat
        self.westLon = westLon
        self.lonSpan = lonSpan
    }

    /// Where `route` lies from its first stamped point to its last, the part
    /// its clock is the time of. A GPX whose untimed start lies on a trail can
    /// have its stamped part a valley away. `nil` for a line with no stamp.
    init?(clockedPartOf route: [RouteCoordinate]) {
        guard let first = route.firstIndex(where: { $0.timestamp != nil }),
              let last = route.lastIndex(where: { $0.timestamp != nil })
        else { return nil }
        self.init(points: route[first...last].lazy.map(\.clCoordinate))
    }

    /// Where `points` lie; `nil` when none of them is a place.
    init?(points: some Sequence<CLLocationCoordinate2D>) {
        var bounds = Bounds()
        for point in points {
            bounds.add(point)
        }
        guard let footprint = bounds.footprint else { return nil }
        self = footprint
    }

    /// Where `stretches` lie, in metres along `profile`; `nil` when they cover
    /// nothing of it. A walk over the first kilometre of a long trail did not
    /// go where its far end lies. At a pause, the points on both sides of it
    /// stand at one distance and both are counted.
    init?(of stretches: [ClosedRange<Double>], along profile: RouteProfile) {
        var bounds = Bounds()
        for stretch in stretches {
            for end in [stretch.lowerBound, stretch.upperBound] {
                if let point = profile.coordinate(atDistance: end) { bounds.add(point) }
            }
            let first = profile.distances.partitioningIndex { $0 >= stretch.lowerBound }
            let past = profile.distances.partitioningIndex { $0 > stretch.upperBound }
            for point in profile.coordinates[first..<past] {
                bounds.add(point)
            }
        }
        guard let footprint = bounds.footprint else { return nil }
        self = footprint
    }

    /// Whether the two boxes come within `margin` metres of each other. The
    /// margin lets a line recorded beside a trail drawn along a meridian, whose
    /// box has no width, still meet it.
    ///
    /// A degree of longitude is measured at the poleward edge of the band the
    /// two could meet in, where it is shortest, so the answer is the same
    /// either way round.
    func meets(_ other: Self, within margin: Double) -> Bool {
        let latitudePad = margin / RouteGeometry.metersPerDegreeLatitude
        // Where the two overlap in latitude, or the gap between them.
        let bandSouth = max(southLat, other.southLat)
        let bandNorth = min(northLat, other.northLat)
        guard bandSouth - bandNorth <= latitudePad else { return false }
        let poleward = min(90, max(abs(bandSouth), abs(bandNorth)) + latitudePad)
        let cosine = cos(poleward * .pi / 180)
        let longitudePad = cosine > 0 ? latitudePad / cosine : .infinity
        let span = lonSpan + 2 * longitudePad
        guard span < 360, other.lonSpan < 360 else { return true }
        // Measured east from this box's padded west edge: inside this arc, or
        // far enough round to wrap onto it.
        var offset = (other.westLon - (westLon - longitudePad)).truncatingRemainder(dividingBy: 360)
        if offset < 0 { offset += 360 }
        return offset <= span || offset + other.lonSpan >= 360
    }
}

/// The extremes of the points seen so far, both ways round the globe.
nonisolated private struct Bounds {
    private var south = Double.infinity
    private var north = -Double.infinity
    /// Longitudes in [-180, 180).
    private var west = Double.infinity
    private var east = -Double.infinity
    /// The same longitudes in [0, 360).
    private var westFromZero = Double.infinity
    private var eastFromZero = -Double.infinity

    /// Passes over a coordinate that is not a place.
    mutating func add(_ point: CLLocationCoordinate2D) {
        guard point.latitude.isFinite, abs(point.latitude) <= 90, point.longitude.isFinite else { return }
        south = min(south, point.latitude)
        north = max(north, point.latitude)
        let normalized = RouteGeometry.normalizedLongitude(point.longitude)
        west = min(west, normalized)
        east = max(east, normalized)
        let fromZero = normalized < 0 ? normalized + 360 : normalized
        westFromZero = min(westFromZero, fromZero)
        eastFromZero = max(eastFromZero, fromZero)
    }

    /// `nil` before a point.
    var footprint: LibraryFootprint? {
        guard south <= north else { return nil }
        guard eastFromZero - westFromZero < east - west else {
            return LibraryFootprint(southLat: south, northLat: north, westLon: west, lonSpan: east - west)
        }
        return LibraryFootprint(
            southLat: south,
            northLat: north,
            westLon: RouteGeometry.normalizedLongitude(westFromZero),
            lonSpan: eastFromZero - westFromZero
        )
    }
}
