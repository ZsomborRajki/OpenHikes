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

    /// Of `found`, one of each element within reach of `coordinate`, nearest
    /// first, marked as added where `held` already has it. Left out instead, a
    /// spot whose only place is on the walk would read as having none.
    ///
    /// *Already has* is the same element only. In the other searches a place of
    /// the hiker's own leaves out what is beside it too
    /// (``TrailPlaceHolding``), and here it does not. One of each is the first
    /// copy in `found`, picked before anything is measured.
    static func suggestions(
        from found: [TrailPlace],
        around coordinate: CLLocationCoordinate2D,
        held: [TrailPlace]
    ) -> [TrailPlaceAroundEntry] {
        let heldElements = Set(held.compactMap(\.osm?.element))
        let nearest = found.lazy
            .compactMap { place in place.osm.map { (place: place, element: $0.element) } }
            .uniqued(on: \.element)
            .compactMap { candidate -> (entry: TrailPlaceAroundEntry, distance: Double)? in
                let distance = RouteGeometry.distanceMeters(from: coordinate, to: candidate.place.clCoordinate)
                guard distance <= matchRadiusMeters else { return nil }
                let isAdded = heldElements.contains(candidate.element)
                return (TrailPlaceAroundEntry(row: TrailPlaceRow(place: candidate.place), isAdded: isAdded), distance)
            }
            .sorted { $0.distance < $1.distance }
            .map(\.entry)
        // Only what can be added counts toward the maximum, so the list ends
        // before the first of those past it.
        var room = maximumSuggestions
        return Array(nearest.prefix { entry in
            if !entry.isAdded { room -= 1 }
            return room >= 0
        })
    }
}

@MainActor
@Observable
final class NearbyPlaceFinder {
    enum Phase: Equatable {
        case idle
        case searching
        /// Answered, by a server or from this device. Only then is an empty
        /// list an answer.
        case found
        /// Refused, whether or not the device had something to suggest.
        case failed(CuratedTrailOutage)
    }

    /// The stored answer, then the live one.
    private(set) var suggestions: [TrailPlaceAroundEntry] = []
    private(set) var phase = Phase.idle

    /// Whether the list has a place to add, and not only ones already on the
    /// walk.
    var offersPlace: Bool { suggestions.contains { !$0.isAdded } }

    @ObservationIgnored private var task: Task<Void, Never>?

    /// Asks what is around `coordinate`.
    @discardableResult func start(
        around coordinate: CLLocationCoordinate2D,
        held: [TrailPlace],
        from source: any TrailPointSourcing
    ) -> Task<Void, Never> {
        task?.cancel()
        phase = .searching
        let area = NearbyPlaceSuggestions.area(around: coordinate)
        let search = Task { [weak self] in
            // Off the area, because a `CLLocationCoordinate2D` is not `Sendable`.
            let here = area.coordinate
            let stored = await source.cachedPlaces(
                near: area,
                showing: Set(TrailPlaceSymbol.allCases),
                limit: TrailPointQuery.maximumStoredResults
            )
            guard let self, !Task.isCancelled else { return }
            suggestions = NearbyPlaceSuggestions.suggestions(from: stored, around: here, held: held)
            do {
                let live = try await source.places(near: area, showing: Set(TrailPlaceSymbol.allCases))
                guard !Task.isCancelled else { return }
                suggestions = NearbyPlaceSuggestions.suggestions(from: live, around: here, held: held)
                phase = .found
            } catch {
                guard !Task.isCancelled else { return }
                // A cancellation from below, of a search nobody withdrew, is no
                // answer either.
                phase = .failed(CuratedTrailOutage(error) ?? .unavailable)
            }
        }
        task = search
        return search
    }

    func cancel() {
        task?.cancel()
        task = nil
    }
}
