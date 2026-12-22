//
//  MapCoordinatorTests+TrailDraftTint.swift
//  OpenHikesTests
//
//  The trail being drawn takes its colour from the map, not the app — see
//  `MapTrailDraftTint.swift`.
//
//  The map's appearance is set by hand rather than by handing it a tile
//  source, because `overrideUserInterfaceStyle` is the whole of what a tile
//  source changes here, and the test process's own appearance is whatever the
//  simulator is in. Each assertion names both variants, so a line resolved
//  against the app instead of the map fails under one of them whichever that
//  is.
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
    private enum Slope {
        static let longitude: Double = -122.0300
        static let south: Double = 37.3300
        static let north: Double = 37.3400
    }

    /// The accent colour's variant for one appearance, as RGBA — the asset's,
    /// which is what the app draws in. `Color.accentColor` bridged to UIKit is
    /// not the same thing everywhere: resolved outside a view, iOS 18 hands
    /// back the system blue for it, where iOS 26 hands back the asset.
    static func accent(_ style: UIUserInterfaceStyle) -> [CGFloat] {
        (UIColor(named: "AccentColor") ?? .clear)
            .resolvedColor(with: UITraitCollection(userInterfaceStyle: style))
            .cgColor.components ?? []
    }

    /// A two-stop draft on a map shown in `style`, with its leg's renderer
    /// and its start pin's view.
    private func draft(
        on style: UIUserInterfaceStyle,
        _ coordinator: MapView.Coordinator
    ) async throws -> (MKMapView, MKPolylineRenderer, MKAnnotationView) {
        let map = makeMap(mapView(), coordinator)
        map.overrideUserInterfaceStyle = style
        trailMaker.setEditing(true)
        for latitude in [Slope.south, Slope.north] {
            trailMaker.appendWaypoint(at: CLLocationCoordinate2D(latitude: latitude, longitude: Slope.longitude))
        }
        await settle(until: "the draft's line to be drawn") {
            !coordinator.trailDraftOverlays.isEmpty
        }
        let line = try #require(coordinator.trailDraftOverlays.first)
        let renderer = try #require(coordinator.mapView(map, rendererFor: line) as? MKPolylineRenderer)
        let pin = try #require(coordinator.trailDraftAnnotations.first)
        let view = try #require(coordinator.mapView(map, viewFor: pin))
        return (map, renderer, view)
    }

    @Test(
        "the draft's line and pins are the accent variant the map is showing",
        arguments: [UIUserInterfaceStyle.light, .dark]
    )
    func draftTintFollowsTheMap(style: UIUserInterfaceStyle) async throws {
        let expected = Self.accent(style)
        #expect(Self.accent(.light) != Self.accent(.dark), "the accent colour has no dark variant to tell apart")
        let coordinator = MapView.Coordinator()
        let (map, renderer, pin) = try await draft(on: style, coordinator)
        defer { detach(map) }

        #expect(renderer.strokeColor?.cgColor.components == expected)
        #expect(pin.layer.backgroundColor?.components == expected)
        // Outlined like a hike's line, in the colour that stands off the map.
        #expect((renderer as? BorderedPolylineRenderer)?.borderColor?.components == Self.mapOutline(on: style))
    }

    /// A stop picked in the search sheet is put down while that sheet is over
    /// the map, and UIKit dims every tint behind a presented sheet. A pin
    /// resolved then kept the grey for good — its layer holds a `CGColor`,
    /// which nothing un-dims when the sheet goes.
    /// The figures of WCAG 2's contrast ratio, and the ratio it asks of text.
    private enum Contrast {
        static let channels = 3
        static let linearBelow = 0.03928
        static let linearDivisor = 12.92
        static let offset = 0.055
        static let scale = 1.055
        static let gamma = 2.4
        static let red = 0.2126
        static let green = 0.7152
        static let blue = 0.0722
        static let weights = [red, green, blue]
        static let flare = 0.05
        static let forText = 4.5
    }

    /// WCAG's contrast between two colours, from their sRGB components.
    private static func contrast(_ first: CGColor, _ second: CGColor) -> Double {
        func luminance(_ color: CGColor) -> Double {
            let parts = (color.components ?? []).map(Double.init)
            // A grey comes as white and alpha, a colour as red, green, blue
            // and alpha.
            let rgb = parts.count > Contrast.channels
                ? Array(parts.prefix(Contrast.channels))
                : Array(repeating: parts.first ?? 0, count: Contrast.channels)
            let linear = rgb.map { part in
                part <= Contrast.linearBelow
                    ? part / Contrast.linearDivisor
                    : pow((part + Contrast.offset) / Contrast.scale, Contrast.gamma)
            }
            return zip(linear, Contrast.weights).reduce(0) { $0 + $1.0 * $1.1 }
        }
        let lighter = max(luminance(first), luminance(second))
        let darker = min(luminance(first), luminance(second))
        return (lighter + Contrast.flare) / (darker + Contrast.flare)
    }

    /// Every pin carries a number now, the start's included, so a number that
    /// cannot be read is a pin that cannot be told from the next. White on
    /// the dark map's bright green was 1.5 to 1.
    @Test(
        "a pin's number stands off the pin, whichever accent the map is showing",
        arguments: [UIUserInterfaceStyle.light, .dark]
    )
    func pinNumbersStandOffThePin(style: UIUserInterfaceStyle) async throws {
        let coordinator = MapView.Coordinator()
        let (map, _, pin) = try await draft(on: style, coordinator)
        defer { detach(map) }
        let label = try #require(pin.viewWithTag(MapView.Coordinator.trailDraftPinNumberTag) as? UILabel)
        let ink = try #require(label.textColor?.cgColor)
        let fill = try #require(pin.layer.backgroundColor)

        #expect(label.text == "1")
        #expect(Self.contrast(ink, fill) >= Contrast.forText, "text needs four and a half to one")
    }

    /// A pin's number and ring are resolved colours, as its fill is, so a
    /// pin already drawn is furnished again when the map's appearance moves
    /// — see ``MapView/Coordinator/refreshTrailDraftTint(on:)``. The view
    /// here is one this suite asked the delegate for, which MapKit does not
    /// hand back, so it is furnished by hand as that refresh furnishes
    /// MapKit's own.
    @Test("a pin drawn again after the map's appearance changes takes the new number colour")
    func pinNumbersFollowTheMap() async throws {
        let coordinator = MapView.Coordinator()
        let (map, _, pin) = try await draft(on: .light, coordinator)
        defer { detach(map) }
        let annotation = try #require(coordinator.trailDraftAnnotations.first)
        let label = try #require(pin.viewWithTag(MapView.Coordinator.trailDraftPinNumberTag) as? UILabel)
        let onLight = label.textColor?.cgColor.components

        map.overrideUserInterfaceStyle = .dark
        coordinator.furnishTrailDraftPin(pin, for: annotation, on: map)
        pin.layer.backgroundColor = MapView.Coordinator.trailDraftTint(on: map).cgColor

        let ink = try #require(label.textColor?.cgColor)
        let fill = try #require(pin.layer.backgroundColor)
        #expect(ink.components != onLight)
        #expect(Self.contrast(ink, fill) >= Contrast.forText)
    }

    @Test("a pin made while a sheet dims the map is still the accent colour")
    func draftTintIgnoresADimmedMap() async throws {
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(), coordinator)
        map.overrideUserInterfaceStyle = .light
        map.tintAdjustmentMode = .dimmed
        defer { detach(map) }
        trailMaker.setEditing(true)
        for latitude in [Slope.south, Slope.north] {
            trailMaker.appendWaypoint(at: CLLocationCoordinate2D(latitude: latitude, longitude: Slope.longitude))
        }
        await settle(until: "the draft's line to be drawn") {
            !coordinator.trailDraftOverlays.isEmpty
        }
        let pin = try #require(coordinator.trailDraftAnnotations.first)
        let view = try #require(coordinator.mapView(map, viewFor: pin))

        #expect(view.layer.backgroundColor?.components == Self.accent(.light))
    }

    /// A leg routed while the stop search is still over the map puts its
    /// time up behind that sheet. `Color.accentColor` bridges to the tint,
    /// which UIKit greys there, so the bubble came out grey beside a green
    /// line.
    @Test(
        "the route's time bubble is the accent colour behind a sheet that dims the map",
        arguments: [UIUserInterfaceStyle.light, .dark]
    )
    func routeTimeIgnoresADimmedMap(style: UIUserInterfaceStyle) async throws {
        let coordinator = MapView.Coordinator()
        let (map, _, _) = try await draft(on: style, coordinator)
        defer { detach(map) }
        await settle(until: "the route's time to be put up") {
            coordinator.trailDraftRouteChoices.times.contains { $0.choice == nil }
        }
        let time = try #require(coordinator.trailDraftRouteChoices.times.first { $0.choice == nil })
        let bubble = try #require(coordinator.mapView(map, viewFor: time) as? TrailDraftTravelTimeView)
        let window = UIWindow(frame: map.frame)
        window.overrideUserInterfaceStyle = style
        window.tintAdjustmentMode = .dimmed
        window.addSubview(bubble)
        defer { bubble.removeFromSuperview() }
        // Filled again where it now stands, as MapKit fills a view it hands
        // out while the map is already behind the sheet.
        bubble.show(time)
        bubble.layoutIfNeeded()

        #expect(bubble.layer.backgroundColor?.components == Self.accent(style))
        #expect(try Self.textContrast(of: bubble) >= Contrast.forText, "text needs four and a half to one")
    }

    /// The contrast between a bubble's text and its capsule, each as it is
    /// drawn where the bubble stands.
    private static func textContrast(of bubble: TravelTimeBubbleView) throws -> Double {
        let label = try #require(bubble.subviews.compactMap { $0 as? UILabel }.first)
        let ink = try #require(label.textColor).resolvedColor(with: label.traitCollection)
        return contrast(ink.cgColor, try #require(bubble.layer.backgroundColor))
    }

    /// The hiker can change the map's style with a walk's bubble up, and
    /// nothing fills the bubble again for that.
    @Test(
        "a bubble already up stays readable when the map's appearance changes",
        arguments: [UIUserInterfaceStyle.light, .dark]
    )
    func timeBubbleFollowsTheMap(style: UIUserInterfaceStyle) throws {
        let map = MKMapView(frame: CGRect(x: 0, y: 0, width: 400, height: 400))
        let window = UIWindow(frame: map.frame)
        window.addSubview(map)
        defer { map.removeFromSuperview() }
        map.overrideUserInterfaceStyle = style == .dark ? .light : .dark
        let place = CLLocationCoordinate2D(latitude: Slope.south, longitude: Slope.longitude)
        let bubble = WalkTimeLeftView(annotation: nil, reuseIdentifier: nil)
        map.addSubview(bubble)
        bubble.show(WalkTimeLeftAnnotation(WalkTimeLeftMark(hikeID: UUID(), coordinate: place, seconds: 3600)))
        map.updateTraitsIfNeeded()
        #expect(try Self.textContrast(of: bubble) >= Contrast.forText)

        map.overrideUserInterfaceStyle = style
        map.updateTraitsIfNeeded()

        #expect(bubble.layer.backgroundColor?.components == Self.accent(style))
        #expect(try Self.textContrast(of: bubble) >= Contrast.forText)
    }
    #endif
}
