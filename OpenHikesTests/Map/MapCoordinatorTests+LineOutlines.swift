//
//  MapCoordinatorTests+LineOutlines.swift
//  OpenHikesTests
//
//  The outline of the lines nobody styles takes its colour from the map:
//  black over a map drawn light, white over one drawn dark — see
//  `MapCoordinator+LineOutlines.swift`. This file holds the recording's line
//  and the trail being drawn, and the colour every suite asks for; the shared
//  hikes' lines are asserted in `MapCoordinatorTests+CommunityRoutes.swift`,
//  and the library's in `MapCoordinatorTests+LibraryLines.swift`, beside the
//  fixtures they draw from.
//
//  The map's appearance is set by hand, as
//  `MapCoordinatorTests+TrailDraftTint.swift` argues, and both appearances
//  are asked, so an outline resolved against the test process instead fails
//  under one of them whichever the simulator is in. A map that turns over is
//  told so by `updateTraitsIfNeeded()`, which a map with no window answers
//  with the trait observers it has.
//

import CoreLocation
import Foundation
import MapKit
@testable import OpenHikes
import SwiftUI
import Testing
#if canImport(UIKit)
import UIKit
#endif

extension MapCoordinatorTests {
    #if canImport(UIKit)
    /// Where the recording and the trail being drawn are laid: two points a
    /// kilometre apart, due north.
    private enum Ground {
        static let longitude: Double = 12.86
        static let south: Double = 47.63
        static let north: Double = 47.64
    }

    /// The outline a line nobody styles wears on a map drawn in `style`, at
    /// full strength, as RGBA.
    static func mapOutline(on style: UIUserInterfaceStyle) -> [CGFloat] {
        UIColor(style == .dark ? Color.white : Color.black).cgColor.components ?? []
    }

    /// A recording's tail on a map drawn in `style`, with its renderer.
    private func recordingTail(
        on style: UIUserInterfaceStyle,
        _ coordinator: MapView.Coordinator
    ) async throws -> (MKMapView, BorderedPolylineRenderer) {
        let map = makeMap(mapView(), coordinator)
        map.overrideUserInterfaceStyle = style
        map.updateTraitsIfNeeded()
        for latitude in [Ground.south, Ground.north] {
            recordingTrace.append(CLLocationCoordinate2D(latitude: latitude, longitude: Ground.longitude))
        }
        await settle(until: "the recording's tail to be drawn") {
            coordinator.recordingTailOverlay != nil
        }
        let tail = try #require(coordinator.recordingTailOverlay)
        let renderer = try #require(coordinator.mapView(map, rendererFor: tail) as? BorderedPolylineRenderer)
        return (map, renderer)
    }

    @Test(
        "a recording's line is outlined in black on a light map and in white on a dark one",
        arguments: [UIUserInterfaceStyle.light, .dark]
    )
    func recordingOutlineFollowsTheMap(style: UIUserInterfaceStyle) async throws {
        let coordinator = MapView.Coordinator()
        let (map, renderer) = try await recordingTail(on: style, coordinator)
        defer { detach(map) }

        #expect(renderer.borderColor?.components == Self.mapOutline(on: style))
    }

    /// Choosing another map moves the map's appearance under a line that is
    /// already drawn, and a renderer holds the colour it was given.
    @Test("a recording's line already drawn takes the new outline when the map turns over")
    func recordingOutlineFollowsAMapThatTurnsOver() async throws {
        let coordinator = MapView.Coordinator()
        let (map, renderer) = try await recordingTail(on: .light, coordinator)
        defer { detach(map) }
        #expect(renderer.borderColor?.components == Self.mapOutline(on: .light), "precondition")

        map.overrideUserInterfaceStyle = .dark
        map.updateTraitsIfNeeded()
        await settle(until: "the drawn line's outline to turn white") {
            renderer.borderColor?.components == Self.mapOutline(on: .dark)
        }
    }

    /// The trail being drawn, with its colour: the accent already followed
    /// the map, and its outline now does too.
    @Test("a leg of the trail being drawn takes the new outline when the map turns over")
    func trailDraftOutlineFollowsAMapThatTurnsOver() async throws {
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(), coordinator)
        map.overrideUserInterfaceStyle = .light
        map.updateTraitsIfNeeded()
        defer { detach(map) }
        trailMaker.setEditing(true)
        for latitude in [Ground.south, Ground.north] {
            trailMaker.appendWaypoint(at: CLLocationCoordinate2D(latitude: latitude, longitude: Ground.longitude))
        }
        await settle(until: "the draft's line to be drawn") {
            !coordinator.trailDraftOverlays.isEmpty
        }
        let line = try #require(coordinator.trailDraftOverlays.first)
        let renderer = try #require(coordinator.mapView(map, rendererFor: line) as? BorderedPolylineRenderer)
        #expect(renderer.borderColor?.components == Self.mapOutline(on: .light), "precondition")

        map.overrideUserInterfaceStyle = .dark
        map.updateTraitsIfNeeded()
        await settle(until: "the drawn leg's outline to turn white") {
            renderer.borderColor?.components == Self.mapOutline(on: .dark)
        }
    }
    #endif
}
