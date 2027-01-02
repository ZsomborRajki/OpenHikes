//
//  SearchCompleter.swift
//  OpenHikes
//
//  Autocomplete suggestions for the search field, from MapKit's
//  `MKLocalSearchCompleter`.
//

import MapKit
import Observation
import os
import RealModule

@Observable
final class SearchCompleter: NSObject, MKLocalSearchCompleterDelegate {
    @ObservationIgnored private static let logger = Logger(
        subsystem: "OpenHikes",
        category: "Search"
    )

    var suggestions: [MKLocalSearchCompletion] = []

    @ObservationIgnored private let completer: MKLocalSearchCompleter?
    /// Whether the next query is worth asking.
    @ObservationIgnored private var policy = SearchQueryPolicy()

    /// Where the map came to rest, for the typed-Return search to be biased by
    /// as well. `@ObservationIgnored`, because it is written on every settle
    /// and no body may re-run for that.
    @ObservationIgnored private(set) var region: MKCoordinateRegion?

    /// UI tests type into the same field to find a hike in the library.
    /// Those words must stay on the device.
    static func mapKitForThisLaunch() -> MKLocalSearchCompleter? {
        guard !AppLaunchEnvironment.isRunningTests else { return nil }
        return MKLocalSearchCompleter()
    }

    /// `completer` is a parameter so that a test can hand in one that records
    /// what it was asked and never asks Apple.
    init(completer: MKLocalSearchCompleter? = SearchCompleter.mapKitForThisLaunch()) {
        self.completer = completer
        super.init()
        guard let completer else { return }
        completer.delegate = self
        // Physical features are the peaks, passes and lakes a hiker types.
        // Without them the completer offers the hotel named after the mountain.
        // `MapSheet.performSearch()` asks for the same three.
        completer.resultTypes = [.address, .pointOfInterest, .physicalFeature]
        // Not `.required`: a hiker looking up a trail they are about to drive
        // to should still find it.
        completer.regionPriority = .default
    }

    /// The map came to rest. Called from `MapView.Coordinator`, never from a
    /// SwiftUI body.
    ///
    /// Without a region both halves of place search are answered globally, and
    /// a common name typed in Bavaria can fly the camera to the other side of
    /// the planet.
    func regionDidSettle(_ region: MKCoordinateRegion) {
        self.region = region
        // MapKit answers an outstanding fragment again whenever `region` is
        // assigned, so a settle that did not move the map is not passed on.
        guard let completer, !Self.isEquivalent(completer.region, region) else { return }
        completer.region = region
    }

    /// Whether two regions are close enough that asking again would return the
    /// same suggestions.
    ///
    /// The tolerance is a millionth of a degree at any zoom, and the relation
    /// is not transitive: settles that each drift a little add up to a move. So
    /// ``regionDidSettle(_:)`` compares against the region MapKit holds and not
    /// the last one it was offered.
    private static func isEquivalent(
        _ lhs: MKCoordinateRegion,
        _ rhs: MKCoordinateRegion
    ) -> Bool {
        let tolerance = 1e-6
        return lhs.center.latitude.isApproximatelyEqual(to: rhs.center.latitude, absoluteTolerance: tolerance)
            && lhs.center.longitude.isApproximatelyEqual(to: rhs.center.longitude, absoluteTolerance: tolerance)
            && lhs.span.latitudeDelta.isApproximatelyEqual(to: rhs.span.latitudeDelta, absoluteTolerance: tolerance)
            && lhs.span.longitudeDelta.isApproximatelyEqual(to: rhs.span.longitudeDelta, absoluteTolerance: tolerance)
    }

    func update(query: String) {
        switch policy.action(for: query) {
        case .cancel:
            // An answer in flight for the fragment just erased would refill the
            // list under an empty field.
            forgetFragment()
            suggestions = []
        case .ignore:
            break
        case .request(let fragment):
            completer?.queryFragment = fragment
        }
    }

    func clear() {
        policy.reset()
        forgetFragment()
        suggestions = []
    }

    /// Stops the completer asking about a fragment nobody is typing any more.
    ///
    /// Cancelling is not enough. `cancel()` leaves `queryFragment` set, and
    /// MapKit answers a set fragment again whenever `region` is assigned
    /// (``regionDidSettle(_:)``), so every pan after a search would ask again
    /// and refill the list.
    private func forgetFragment() {
        completer?.cancel()
        completer?.queryFragment = ""
    }

    /// Ends autocomplete for a search the hiker has finished, and records
    /// `query` as answered, so that its echo through ``update(query:)`` is not
    /// asked again.
    func commit(query: String) {
        policy.commit(query: query)
        forgetFragment()
        suggestions = []
    }

    func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        // An answer that lands after the fragment was forgotten is for a search
        // that has ended.
        guard !completer.queryFragment.isEmpty else { return }
        suggestions = completer.results
    }

    func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        // The hiker is shown nothing, because suggestions are a convenience.
        // Logged, or a completer that always fails would leave no trace.
        Self.logger.debug(
            "Search completion failed: \(error.localizedDescription, privacy: .public)"
        )
        suggestions = []
    }
}
