//
//  ReverseGeocode.swift
//  OpenHikes
//
//  *What is here*, asked of MapKit on every release the app supports, and what
//  an answer says, read the same way on each: `MKReverseGeocodingRequest` on
//  iOS 26 and later, and `CLGeocoder` below it, its placemark wrapped in an
//  `MKMapItem`.
//
//  The two differ in where they place an answer, measured for the pins
//  `TrailStopNameTests` records: MapKit puts an area's at the area's middle,
//  once 1.8 km from the pin, and Core Location puts every answer at the pin
//  itself. ``TrailStopName`` reads the difference.
//

import Contacts
import CoreLocation
import MapKit
import os

/// One reverse geocode, which its holder can cancel and tell apart from a
/// later one by identity.
@MainActor
final class ReverseGeocode {
    private let location: CLLocation
    /// `MKReverseGeocodingRequest` on iOS 26 and later, `CLGeocoder` below.
    private let request: AnyObject

    /// `nil` for a location MapKit will not accept.
    init?(location: CLLocation) {
        if #available(iOS 26.0, *) {
            guard let mapKitRequest = MKReverseGeocodingRequest(location: location) else { return nil }
            request = mapKitRequest
        } else {
            guard CLLocationCoordinate2DIsValid(location.coordinate) else { return nil }
            request = CLGeocoder()
        }
        self.location = location
    }

    /// What MapKit knows about the location, best answer first.
    var mapItems: [MKMapItem] {
        get async throws {
            if #available(iOS 26.0, *), let mapKitRequest = request as? MKReverseGeocodingRequest {
                return try await mapKitRequest.mapItems
            }
            guard let geocoder = request as? CLGeocoder else { return [] }
            let placemarks = try await geocoder.reverseGeocodeLocation(location)
            return placemarks.map { placemark in
                let item = MKMapItem(placemark: MKPlacemark(placemark: placemark))
                // A map item made from a placemark has no zone of its own,
                // and the forecast reads its days in this one.
                item.timeZone = placemark.timeZone
                return item
            }
        }
    }

    func cancel() {
        if #available(iOS 26.0, *), let mapKitRequest = request as? MKReverseGeocodingRequest {
            mapKitRequest.cancel()
        } else {
            (request as? CLGeocoder)?.cancelGeocode()
        }
    }
}

/// One reverse geocode at a time: another cancels the one before, so that an
/// earlier answer cannot land after a later one.
@MainActor
final class LatestReverseGeocode {
    private let logger: Logger
    private var request: ReverseGeocode?

    init(logger: Logger) {
        self.logger = logger
    }

    /// The best answer for `coordinate`, or `nil` where there is none, the
    /// request failed, or another was made meanwhile.
    func mapItem(at coordinate: CLLocationCoordinate2D) async -> MKMapItem? {
        request?.cancel()
        let location = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        guard let pending = ReverseGeocode(location: location) else { return nil }
        request = pending
        do {
            let items = try await pending.mapItems
            guard request === pending else { return nil }
            request = nil
            return items.first
        } catch {
            // Logged and no more: a hiker can do nothing about it.
            logger.debug("Naming a place failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }
}

nonisolated extension MKMapItem {
    /// A map item standing at `coordinate` with no address: the two ends of a
    /// leg handed to `MKDirections`.
    static func standing(at coordinate: CLLocationCoordinate2D) -> MKMapItem {
        if #available(iOS 26.0, *) {
            return MKMapItem(
                location: CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude),
                address: nil
            )
        }
        return MKMapItem(placemark: MKPlacemark(coordinate: coordinate))
    }

    /// Where the item stands.
    var standingLocation: CLLocation {
        if #available(iOS 26.0, *) {
            return location
        }
        return placemark.location ?? CLLocation(
            latitude: placemark.coordinate.latitude,
            longitude: placemark.coordinate.longitude
        )
    }

    /// The city the item is in.
    var cityName: String? {
        if #available(iOS 26.0, *) {
            return addressRepresentations?.cityName
        }
        return placemark.locality
    }

    /// MapKit's short address. Below 26 it is the thing of interest the
    /// placemark stands at or its name, then its locality.
    var shortAddressLine: String? {
        if #available(iOS 26.0, *) {
            return address?.shortAddress
        }
        return Self.joined([placemark.areasOfInterest?.first ?? placemark.name, placemark.locality])
    }

    /// MapKit's whole address. Below 26 it is the postal address, led by the
    /// thing of interest the placemark stands at, which MapKit's own puts
    /// first.
    var fullAddressLine: String? {
        if #available(iOS 26.0, *) {
            return address?.fullAddress
        }
        let postal = placemark.postalAddress.map { address in
            CNPostalAddressFormatter.string(from: address, style: .mailingAddress)
                .split(whereSeparator: \.isNewline)
                .joined(separator: ", ")
        }
        let feature = placemark.areasOfInterest?.first
        if let feature, let postal, postal.contains(feature) {
            return postal
        }
        return Self.joined([feature, postal])
    }

    /// The parts that have anything in them, in order and once each.
    private static func joined(_ parts: [String?]) -> String? {
        var kept: [String] = []
        for part in parts.compactMap({ $0?.trimmingCharacters(in: .whitespaces) })
        where !part.isEmpty && !kept.contains(part) {
            kept.append(part)
        }
        return kept.isEmpty ? nil : kept.joined(separator: ", ")
    }
}
