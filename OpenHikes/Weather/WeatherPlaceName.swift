//
//  WeatherPlaceName.swift
//  OpenHikes
//
//  The city a forecast is for, and its time zone.
//
//  A trail's sheet is headed with the city it is in, because the subject's own
//  name is the hike's title and says nothing of where the forecast is for.
//
//  The zone is what WeatherKit leaves out: a `DayWeather` is dated at midnight
//  there. So a searched place is looked up too, for its zone alone. `me` is
//  not, because *here* is the reader's own zone.
//
//  A seam because it reaches the network (*Deliberate test seams* in
//  `AGENTS.md`). A launch without it heads the sheet with the subject's name
//  and draws the times in the reader's zone.
//

import CoreLocation
import Foundation
import MapKit
import os

nonisolated struct WeatherPlaceDescription: Equatable, Sendable {
    /// The city the coordinate falls in, `nil` on open hillside.
    var cityName: String?
    /// The zone the forecast's clock times and days belong to.
    var timeZone: TimeZone?
}

/// Main-actor because MapKit answers there whoever asks.
@MainActor
protocol WeatherPlaceNaming: AnyObject {
    /// The city `coordinate` falls in and its time zone, or `nil` for any
    /// failure.
    func place(at coordinate: CLLocationCoordinate2D) async -> WeatherPlaceDescription?
}

/// MapKit's own answer.
@MainActor
final class GeocodedWeatherPlaceNames: WeatherPlaceNaming {
    private static let logger = Logger(subsystem: "OpenHikes", category: "Weather")

    /// The last request, cancelled when another is made, so that an earlier
    /// answer cannot land after a later one.
    private var request: ReverseGeocode?

    func place(at coordinate: CLLocationCoordinate2D) async -> WeatherPlaceDescription? {
        request?.cancel()
        let location = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        guard let pending = ReverseGeocode(location: location) else { return nil }
        request = pending
        do {
            let items = try await pending.mapItems
            guard request === pending else { return nil }
            request = nil
            // The city and nothing else, unlike ``GeocodedAreaNames``, which
            // falls back to the map item's name: the sheet has the hike's
            // title, which is better than a street's. With no city, the zone
            // is still worth having.
            guard let item = items.first else { return nil }
            return WeatherPlaceDescription(
                cityName: item.cityName,
                timeZone: item.timeZone
            )
        } catch {
            // Logged and no more: a hiker can do nothing about it.
            Self.logger.debug(
                "Naming a forecast's place failed: \(error.localizedDescription, privacy: .public)"
            )
            return nil
        }
    }
}
