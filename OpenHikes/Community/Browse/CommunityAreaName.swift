//
//  CommunityAreaName.swift
//  OpenHikes
//
//  What to call the area a nearby answer came from: "Near Esztergom" over the
//  rows.
//
//  A seam, because it reaches the network: ``OpenHikesModel`` hands the browser
//  `nil` in the launches whose transport is `nil`. Main-actor, because
//  `MKReverseGeocodingRequest.mapItems` is declared `NS_SWIFT_UI_ACTOR` and
//  delivers there whatever the caller does, as `CLGeocoder` does below iOS 26
//  (``ReverseGeocode``).
//

import CoreLocation
import Foundation
import MapKit
import os

/// Turns a searched area into something to call it.
@MainActor
protocol CommunityAreaNaming: AnyObject {
    /// The place `area` is centered on, or `nil` for any failure: the list has
    /// a plain heading to fall back to.
    func name(for area: CommunitySearchArea) async -> String?
}

/// MapKit's own answer.
@MainActor
final class GeocodedAreaNames: CommunityAreaNaming {
    private static let logger = Logger(subsystem: "OpenHikes", category: "Community")

    /// The last request, cancelled when another is made: there is only one
    /// heading.
    private var request: ReverseGeocode?

    func name(for area: CommunitySearchArea) async -> String? {
        request?.cancel()
        let location = CLLocation(latitude: area.latitude, longitude: area.longitude)
        guard let pending = ReverseGeocode(location: location) else { return nil }
        request = pending
        do {
            let items = try await pending.mapItems
            guard request === pending else { return nil }
            request = nil
            // The city rather than the address: a street is a smaller thing
            // than the area this describes.
            return items.first.flatMap { item in
                item.cityName ?? item.name
            }
        } catch {
            Self.logger.debug(
                "Naming a searched area failed: \(error.localizedDescription, privacy: .public)"
            )
            return nil
        }
    }
}
