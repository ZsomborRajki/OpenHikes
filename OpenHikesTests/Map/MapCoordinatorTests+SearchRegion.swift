//
//  MapCoordinatorTests+SearchRegion.swift
//  OpenHikesTests
//
//  The map's settled region reaches ``SearchCompleter``, whose
//  ``SearchCompleter/regionDidSettle(_:)`` says what a search without one
//  answers. Only the hand-over is asserted, never MapKit's ranking, and which
//  settles are passed on to MapKit is ``SearchCompleterRegionTests``'.
//

import CoreLocation
import Foundation
import MapKit
@testable import OpenHikes
import RealModule
import Testing

extension MapCoordinatorTests {
    private static func searchRegion(
        latitude: Double = 47.63,
        longitude: Double = 12.86,
        spanDegrees: Double = 0.2
    ) -> MKCoordinateRegion {
        MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: latitude, longitude: longitude),
            span: MKCoordinateSpan(latitudeDelta: spanDegrees, longitudeDelta: spanDegrees)
        )
    }

    @Test("a completer that has never been told where the map is has no region")
    func searchCompleterStartsWithoutARegion() {
        #expect(
            SearchCompleter().region == nil,
            "a region invented before the map has settled would bias the first query to nowhere"
        )
    }

    @Test("a settled region reaches the completer")
    func searchCompleterTakesTheSettledRegion() throws {
        let completer = SearchCompleter()
        let region = Self.searchRegion()
        completer.regionDidSettle(region)

        let stored = try #require(completer.region)
        #expect(stored.center.latitude == region.center.latitude)
        #expect(stored.center.longitude == region.center.longitude)
        #expect(stored.span.latitudeDelta == region.span.latitudeDelta)
    }

    @Test("a second settle replaces the first")
    func searchCompleterFollowsTheMap() throws {
        let completer = SearchCompleter()
        completer.regionDidSettle(Self.searchRegion())
        completer.regionDidSettle(Self.searchRegion(latitude: 48.03, longitude: 11.5))

        let stored = try #require(completer.region)
        #expect(stored.center.latitude == 48.03)
        #expect(stored.center.longitude == 11.5)
    }

    /// The settled region, because `mapViewDidChangeVisibleRegion` fires per
    /// frame through a pan.
    @Test("the coordinator hands the settled region to place search")
    func settledRegionReachesPlaceSearch() throws {
        #if os(iOS)
        let completer = SearchCompleter()
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(searchCompleter: completer), coordinator)
        defer { detach(map) }

        map.region = Self.searchRegion(latitude: 47.63, longitude: 12.86, spanDegrees: 0.1)
        coordinator.mapView(map, regionDidChangeAnimated: false)

        let stored = try #require(
            completer.region,
            "the settle that feeds the community list must feed place search too"
        )
        #expect(stored.center.latitude.isApproximatelyEqual(to: map.region.center.latitude, absoluteTolerance: 0.001))
        #expect(stored.center.longitude.isApproximatelyEqual(to: map.region.center.longitude, absoluteTolerance: 0.001))
        #endif
    }
}
