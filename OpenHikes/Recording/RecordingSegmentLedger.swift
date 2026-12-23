//
//  RecordingSegmentLedger.swift
//  OpenHikes
//
//  The segments a recording's pauses have cut it into so far.
//
//  Fed to the same builder a saved hike's segments are read by
//  (``RouteSegments``), because a second set of rules here would show one
//  figure during the walk and another on the saved hike.
//
//  Fed from ``RecordingDistanceAccumulator/append(_:)``, which every kept fix
//  passes through once, live and on a replay of the journal. So the minutes an
//  auto-pause takes back out of the journal leave the segments too.

import Foundation
import OpenHikesData

nonisolated struct RecordingSegmentLedger: Sendable, Equatable {
    private var builder = RouteSegments.Builder()
    private var previous: RouteCoordinate?
    /// The recording's distance, which the segments add up to.
    private var distanceMeters = 0.0

    /// Every segment so far, the one in progress last, or none until a pause
    /// has cut the walk: one segment is the walk itself.
    var shown: [RouteSegment] {
        let reading = builder
        return reading.finish(distanceMeters: distanceMeters)
    }

    /// - Parameter distanceMeters: the recording's distance once `point` is
    ///   counted.
    mutating func record(_ point: RecordingPoint, distanceMeters: Double) {
        let coordinate = point.routeCoordinate
        builder.consume(coordinate, segmentMeters: previous.map(coordinate.legMeters(from:)) ?? 0)
        previous = coordinate
        self.distanceMeters = distanceMeters
    }
}
