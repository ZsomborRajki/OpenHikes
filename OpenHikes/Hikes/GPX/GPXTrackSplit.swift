//
//  GPXTrackSplit.swift
//  OpenHikes
//
//  Which of a multi-track file's hikes each of its loose waypoints belongs to.
//
//  A `<wpt>` is a child of `<gpx>`, not of any `<trk>`, so a file with three
//  days in it says nothing about which day the hut was on. The line does: a
//  waypoint belongs to the track it lies on, by the rule a drawn trail's save
//  already uses for its places — within ``TrailPlaceAnchor/touchedOffRouteMeters``
//  of the route (``TrailPlaceOrder``). One that lies on two goes to the nearer;
//  one that lies on none is dropped rather than pinned to a day it was never
//  part of, and the confirmation says how many were. Every place a track takes
//  is kept here: the cap on places is the import's, spent on the tracks the
//  hiker chooses (``GPXImport/placesKept(of:)``).
//
//  "The route" is the ground the track walked: its walked legs and the fixes
//  it recorded. The leg joining two of its `<trkseg>`s is a pause, and a pause
//  is not trail (``RouteBoundary``), so a waypoint lying only on that join
//  lies on no track.
//

import Algorithms
import CoreLocation
import Foundation
import OpenHikesData
import OpenHikesShared

nonisolated struct GPXTrackSplit {
    private let tracks: [[Block]]

    init(_ routes: [[RouteCoordinate]]) {
        tracks = routes.map(Self.blocks)
    }

    /// `items` by track, in the order the tracks and the items were given:
    /// each on the nearest track it lies on, the first of them on a tie, or
    /// on none.
    func assign<Item>(_ items: [Item], at coordinate: (Item) -> CLLocationCoordinate2D) -> [[Item]] {
        var assigned = Array(repeating: [Item](), count: tracks.count)
        for item in items {
            let place = coordinate(item)
            let nearest = tracks.indices
                .compactMap { track in Self.offRouteMeters(of: place, along: tracks[track]).map { (track, $0) } }
                .min { $0.1 < $1.1 }
            guard let nearest, nearest.1 <= TrailPlaceAnchor.touchedOffRouteMeters else { continue }
            assigned[nearest.0].append(item)
        }
        return assigned
    }

    /// How far `place` is from the nearest piece of the blocks it may touch,
    /// or `nil` where it can touch none.
    private static func offRouteMeters(of place: CLLocationCoordinate2D, along blocks: [Block]) -> Double? {
        blocks.lazy.filter { $0.mayTouch(place) }.map { $0.offRouteMeters(of: place) }.min()
    }

    private static func blocks(of route: [RouteCoordinate]) -> [Block] {
        // The import leaves a one-point track out after this split, and a
        // waypoint handed to it would go with it, uncounted.
        guard route.count > 1 else { return [] }
        let runs = route.trailRuns
        let pieces = runs.walkedLegs.map { Piece(start: route[$0].clCoordinate, end: route[$0 + 1].clCoordinate) }
            + runs.loneFixes.map { Piece(start: route[$0].clCoordinate, end: nil) }
        return pieces.chunks(ofCount: piecesPerBlock).map(Block.init)
    }

    private static let piecesPerBlock = 64

    /// A walked leg, or a fix with a pause on both sides, which has no `end`.
    private struct Piece {
        let start: CLLocationCoordinate2D
        let end: CLLocationCoordinate2D?

        func offRouteMeters(of place: CLLocationCoordinate2D) -> Double {
            guard let end else { return RouteGeometry.distanceMeters(from: place, to: start) }
            return RouteGeometry.project(place, onSegmentFrom: start, to: end).offRouteMeters
        }
    }

    /// A run of a track's pieces and the box they lie in, so that a waypoint
    /// is measured only against the pieces it could be on.
    private struct Block {
        private let pieces: ArraySlice<Piece>
        private var south = Double.infinity
        private var north = -Double.infinity
        /// The west and east edges in degrees from `origin`, each step taken
        /// the short way: a block across ±180° is as wide as what it covers.
        private var west = 0.0
        private var east = 0.0
        private let origin: Double

        init(_ pieces: ArraySlice<Piece>) {
            self.pieces = pieces
            origin = pieces.first?.start.longitude ?? 0
            var longitude = 0.0
            var previous = origin
            for piece in pieces {
                for point in [piece.start, piece.end ?? piece.start] {
                    longitude += RouteGeometry.normalizedLongitudeDelta(point.longitude - previous)
                    previous = point.longitude
                    south = min(south, point.latitude)
                    north = max(north, point.latitude)
                    west = min(west, longitude)
                    east = max(east, longitude)
                }
            }
        }

        /// Whether the box, grown by the touching distance, holds `place`.
        ///
        /// The margin is taken at the place's own latitude, as
        /// ``RouteGeometry/project(_:onSegmentFrom:to:)`` takes its metres, so
        /// it is never short of the touching distance, however near a pole.
        func mayTouch(_ place: CLLocationCoordinate2D) -> Bool {
            let margin = TrailPlaceAnchor.touchedOffRouteMeters / Self.metersPerDegree
            guard (south - margin...north + margin).contains(place.latitude) else { return false }
            let longitudeMargin = margin / cos(place.latitude * .pi / 180)
            // Grown to half the way round, the box can hold a place whose
            // short way from `origin` runs the other way.
            guard east - west + 2 * longitudeMargin < 180 else { return true }
            let offset = RouteGeometry.normalizedLongitudeDelta(place.longitude - origin)
            return (west - longitudeMargin...east + longitudeMargin).contains(offset)
        }

        func offRouteMeters(of place: CLLocationCoordinate2D) -> Double {
            pieces.reduce(.infinity) { min($0, $1.offRouteMeters(of: place)) }
        }

        /// A little under a degree of latitude's length, so the margin it
        /// yields is a little over the distance.
        private static let metersPerDegree = 110_000.0
    }
}
