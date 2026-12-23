//
//  RecordingPlaceName.swift
//  OpenHikes
//
//  What to call the town a recording started in: MapKit's city, read through
//  ``ReverseGeocode``, and never the street or summit a trail maker's stop is
//  named for (``TrailStopName``). The answer is held to no distance: one about
//  the area, kilometres from the spot, is what is asked for. A forest's
//  municipality came back from 12 km off.
//
//  A seam, because it reaches the network: the composition root hands the
//  recorder `nil` under tests (*Deliberate test seams* in `AGENTS.md`).
//
//  Main-actor, because `MKReverseGeocodingRequest.mapItems` is, and
//  `CLGeocoder` calls back on the main thread below iOS 26.

import CoreLocation
import Foundation
import MapKit
import os

/// Turns the coordinate a recording started at into the town it started in.
@MainActor
protocol RecordingPlaceNaming {
    /// The city `coordinate` falls in, or `nil` when there is nothing to call
    /// it: a failure of any kind is the same answer.
    func cityName(at coordinate: CLLocationCoordinate2D) async -> String?
}

/// MapKit's own answer, the one the forecast's sheet is headed with.
@MainActor
struct GeocodedRecordingPlaceNames: RecordingPlaceNaming {
    private static let logger = Logger(subsystem: "OpenHikes", category: "HikeRecorder")

    func cityName(at coordinate: CLLocationCoordinate2D) async -> String? {
        let location = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        guard let request = ReverseGeocode(location: location) else { return nil }
        do {
            return try await request.mapItems.first?.cityName
        } catch {
            // Logged and no more: the hiker cannot act on it, and the walk is
            // named for the time of day.
            Self.logger.debug(
                "Naming where a recording started failed: \(error.localizedDescription, privacy: .public)"
            )
            return nil
        }
    }
}
