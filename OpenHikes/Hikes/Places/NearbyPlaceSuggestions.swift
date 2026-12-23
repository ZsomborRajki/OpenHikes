//
//  NearbyPlaceSuggestions.swift
//  OpenHikes
//
//  What OpenStreetMap has mapped where the hiker is standing: the first thing
//  the recording screen's *Add Place* offers, so that a hiker at a hut gets the
//  hut and need not type its name.
//
//  What the device already keeps near here is offered at once, and a live
//  answer replaces it if one arrives. Neither may block *add my own*, because
//  the signal is often poor.
//

import Algorithms
import CoreLocation
import Foundation
import Observation
import OpenHikesData

nonisolated enum NearbyPlaceSuggestions {
    /// How close a mapped place must be to count as *here*. Wider than
    /// ``TrailPlaceAnchor/touchedOffRouteMeters``, because it is measured from
    /// where the hiker stands, which is the hut's terrace and not the center of
    /// its roof.
    static let matchRadiusMeters: Double = 150

    static let maximumSuggestions = 8

    static func area(around coordinate: CLLocationCoordinate2D) -> CommunitySearchArea {
        CommunitySearchArea(coordinate: coordinate, radiusMeters: matchRadiusMeters)
    }

    /// Of `found`, one of each element within reach of `coordinate` that `held`
    /// does not already have, nearest first.
    ///
    /// *Already has* is the same element only, not the 25 m the other searches
    /// use: a hiker between the hut and its spring wants to choose. One of each
    /// is the first copy in `found`, picked before anything is measured.
    static func suggestions(
        from found: [TrailPlace],
        around coordinate: CLLocationCoordinate2D,
        excluding held: [TrailPlace]
    ) -> [TrailPlace] {
        let heldElements = Set(held.compactMap(\.osm?.element))
        return found.lazy
            .compactMap { place in place.osm.map { (place: place, element: $0.element) } }
            .filter { !heldElements.contains($0.element) }
            .uniqued(on: \.element)
            .compactMap { candidate -> (place: TrailPlace, distance: Double)? in
                let distance = RouteGeometry.distanceMeters(from: coordinate, to: candidate.place.clCoordinate)
                guard distance <= matchRadiusMeters else { return nil }
                return (candidate.place, distance)
            }
            .min(count: maximumSuggestions) { $0.distance < $1.distance }
            .map(\.place)
    }
}

@MainActor
@Observable
final class NearbyPlaceFinder {
    /// The stored answer, then the live one.
    private(set) var suggestions: [TrailPlace] = []
    private(set) var isSearching = false
    private(set) var outage: CuratedTrailOutage?

    @ObservationIgnored private var task: Task<Void, Never>?

    nonisolated deinit { /* intentionally empty */ }

    /// Asks what is around `coordinate`.
    @discardableResult func start(
        around coordinate: CLLocationCoordinate2D,
        excluding held: [TrailPlace],
        from source: any TrailPointSourcing
    ) -> Task<Void, Never> {
        task?.cancel()
        isSearching = true
        outage = nil
        let area = NearbyPlaceSuggestions.area(around: coordinate)
        let latitude = coordinate.latitude
        let longitude = coordinate.longitude
        let search = Task { [weak self] in
            let here = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
            let stored = await source.cachedPlaces(
                near: area,
                showing: Set(TrailPlaceSymbol.allCases),
                limit: TrailPointQuery.maximumStoredResults
            )
            guard let self, !Task.isCancelled else { return }
            suggestions = NearbyPlaceSuggestions.suggestions(from: stored, around: here, excluding: held)
            do {
                let live = try await source.places(near: area, showing: Set(TrailPlaceSymbol.allCases))
                guard !Task.isCancelled else { return }
                suggestions = NearbyPlaceSuggestions.suggestions(from: live, around: here, excluding: held)
            } catch {
                guard !Task.isCancelled else { return }
                outage = CuratedTrailOutage(error)
            }
            isSearching = false
        }
        task = search
        return search
    }

    func cancel() {
        task?.cancel()
        task = nil
    }
}
