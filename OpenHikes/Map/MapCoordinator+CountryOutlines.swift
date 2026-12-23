//
//  MapCoordinator+CountryOutlines.swift
//  OpenHikes
//
//  *Offline Maps*' half of the map (``OfflineCountryOutlines``): an outline
//  round every area it lists, filled where the area is downloaded and bolder
//  where its row is chosen.
//
//  The list is some four hundred areas and two and a half thousand rings, and
//  an area of islands, such as Nunavut or Indonesia, has hundreds on its own.
//  So an area is one overlay and one renderer, not one a ring, and choosing a
//  row draws again only the areas whose look it changed.
//
//  Colored for the map and not for the phone, as the trail maker's line is:
//  `MapTrailDraftTint.swift` says why. So every outline is drawn again when the
//  map's appearance changes.
//

import MapKit

/// An area's outline, every ring of it.
nonisolated final class OfflineCountryPolygon: MKMultiPolygon {
    private(set) var countryID = ""

    static func make(countryID: String, outline: [[[Double]]]) -> OfflineCountryPolygon {
        let rings = outline.map { ring in
            var coordinates = ring.compactMap { pair -> CLLocationCoordinate2D? in
                guard pair.count >= 2 else { return nil }
                return CLLocationCoordinate2D(latitude: pair[1], longitude: pair[0])
            }
            return MKPolygon(coordinates: &coordinates, count: coordinates.count)
        }
        let polygon = OfflineCountryPolygon(rings)
        polygon.countryID = countryID
        return polygon
    }
}

struct CountryOutlineMapState {
    struct Look: Equatable {
        var isInstalled: Bool
        var isSelected: Bool
    }

    var polygons: [OfflineCountryPolygon] = []
    /// The areas the polygons were last checked against.
    var drawn: [OfflineCountryManifest.Country] = []
    var renderers: [ObjectIdentifier: MKMultiPolygonRenderer] = [:]
    /// How each area was last drawn, by its id.
    var looks: [String: Look] = [:]
    weak var outlines: OfflineCountryOutlines?
}

extension MapView.Coordinator {
    func observeCountryOutlines(_ outlines: OfflineCountryOutlines, on mapView: MKMapView) {
        countryOutlineMap.outlines = outlines
        trackCountryOutlines(outlines, on: mapView)
        #if os(iOS)
        // Another map drawn, or the phone turning over under Apple's.
        mapView.registerForTraitChanges(
            [UITraitUserInterfaceStyle.self]
        ) { [weak self] (map: MKMapView, _: UITraitCollection) in
            self?.restyleCountryOutlines(on: map)
        }
        #endif
    }

    private func trackCountryOutlines(_ outlines: OfflineCountryOutlines, on mapView: MKMapView) {
        applyCountryOutlines(outlines, on: mapView)
        reobserving(self, mapView, outlines) {
            _ = outlines.isActive
            _ = outlines.countries
            _ = outlines.installedIDs
            _ = outlines.selectedID
        } onChange: { coordinator, map, model in
            coordinator.trackCountryOutlines(model, on: map)
        }
    }

    private func applyCountryOutlines(_ outlines: OfflineCountryOutlines, on mapView: MKMapView) {
        let shown = outlines.isActive ? outlines.countries : []
        // An area the list keeps under its id with a new outline is drawn
        // again, or a tap would choose by a shape the map does not show.
        let isReshaped = !countryOutlineMap.drawn.elementsEqual(shown) { drawn, listed in
            drawn.id == listed.id && drawn.outline == listed.outline
        }
        // Kept even when nothing moved. The next pass then compares outlines
        // that share storage, which Swift does without reading a point.
        countryOutlineMap.drawn = shown
        if isReshaped {
            mapView.removeOverlays(countryOutlineMap.polygons)
            countryOutlineMap.renderers = [:]
            countryOutlineMap.looks = [:]
            countryOutlineMap.polygons = shown.map { country in
                OfflineCountryPolygon.make(countryID: country.id, outline: country.outline)
            }
            // Over the map's own tiles and hiking routes and under every line,
            // which all share one level.
            let ground = groundOverlayCount(on: mapView)
            for (index, polygon) in countryOutlineMap.polygons.enumerated() {
                mapView.insertOverlay(polygon, at: ground + index, level: .aboveLabels)
            }
        }
        for polygon in countryOutlineMap.polygons {
            let look = Self.countryOutlineLook(of: polygon.countryID, outlines: outlines)
            guard countryOutlineMap.looks[polygon.countryID] != look,
                  let renderer = countryOutlineMap.renderers[ObjectIdentifier(polygon)]
            else { continue }
            style(renderer, as: look, for: polygon.countryID, on: mapView)
            renderer.setNeedsDisplay()
        }
    }

    /// Draws every outline again in the colors the map now calls for.
    private func restyleCountryOutlines(on mapView: MKMapView) {
        guard let outlines = countryOutlineMap.outlines else { return }
        for polygon in countryOutlineMap.polygons {
            guard let renderer = countryOutlineMap.renderers[ObjectIdentifier(polygon)] else { continue }
            let look = Self.countryOutlineLook(of: polygon.countryID, outlines: outlines)
            style(renderer, as: look, for: polygon.countryID, on: mapView)
            renderer.setNeedsDisplay()
        }
    }

    /// How many overlays at the bottom are the map itself.
    private func groundOverlayCount(on mapView: MKMapView) -> Int {
        mapView.overlays(in: .aboveLabels).prefix { $0 is TileOverlay || $0 is HikingRoutesOverlay }.count
    }

    func countryOutlineRenderer(for overlay: MKOverlay, on mapView: MKMapView) -> MKOverlayRenderer? {
        guard let polygon = overlay as? OfflineCountryPolygon else { return nil }
        let renderer = MKMultiPolygonRenderer(multiPolygon: polygon)
        if let outlines = countryOutlineMap.outlines {
            let look = Self.countryOutlineLook(of: polygon.countryID, outlines: outlines)
            style(renderer, as: look, for: polygon.countryID, on: mapView)
        }
        countryOutlineMap.renderers[ObjectIdentifier(polygon)] = renderer
        return renderer
    }

    private static func countryOutlineLook(
        of id: String,
        outlines: OfflineCountryOutlines
    ) -> CountryOutlineMapState.Look {
        CountryOutlineMapState.Look(
            isInstalled: outlines.installedIDs.contains(id),
            isSelected: outlines.selectedID == id
        )
    }

    private func style(
        _ renderer: MKMultiPolygonRenderer,
        as look: CountryOutlineMapState.Look,
        for id: String,
        on mapView: MKMapView
    ) {
        countryOutlineMap.looks[id] = look
        #if os(iOS)
        let traits = Self.mapTraits(of: mapView)
        let tint = Self.accentAsset.resolvedColor(with: traits)
        let plain = UIColor.secondaryLabel.resolvedColor(with: traits)
        renderer.strokeColor = look.isSelected || look.isInstalled ? tint : plain
        renderer.fillColor = tint.withAlphaComponent(
            look.isInstalled ? Self.installedFill : (look.isSelected ? Self.selectedFill : 0)
        )
        #endif
        renderer.lineWidth = look.isSelected ? Self.selectedOutlineWidth : Self.outlineWidth
    }

    /// Answers whether the tap chose the country under it.
    func handleCountryOutlineTap(at point: CGPoint, in mapView: MKMapView) -> Bool {
        guard let outlines = countryOutlineMap.outlines, outlines.isActive else { return false }
        // The hiker's own dot stands on the country they are most likely to want.
        guard !isTapClaimed(at: point, in: mapView) || isOnPassiveDot(at: point, in: mapView) else { return false }
        return outlines.select(at: mapView.convert(point, toCoordinateFrom: mapView))
    }

    private static let outlineWidth: CGFloat = 1.5
    private static let selectedOutlineWidth: CGFloat = 3
    private static let installedFill: CGFloat = 0.22
    private static let selectedFill: CGFloat = 0.1
}
