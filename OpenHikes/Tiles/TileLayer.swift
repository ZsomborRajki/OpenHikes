//
//  TileLayer.swift
//  OpenHikes
//
//  Layers drawn *over* whichever map is selected. Not in ``TileProvider/all``,
//  where each would be a map to choose, with a preview card, a paywall and
//  download flags to answer for. There is one, which the app draws itself from
//  squares (`HikingRoutesRenderer.swift`).
//

import Foundation

/// What is drawn above the selected map and below the route.
nonisolated struct TileLayer: Identifiable, Hashable, Sendable {
    /// Names the layer to the map, which rebuilds its overlay only when this
    /// changes. Never the same as any provider's.
    let id: String
    /// Required credits, added to the selected map's own. See
    /// ``TileAttribution/drawn(base:layer:)``.
    let attribution: TileAttribution
}

nonisolated extension TileLayer {
    /// OpenStreetMap's marked hiking routes. Credited to OpenStreetMap alone,
    /// because a credit on the map names whose data is shown: the look is
    /// Waymarked Trails', which the caption under its pictures says
    /// (``HikingRoutesPicker``).
    static let hikingRoutes = TileLayer(
        id: "hiking_routes",
        attribution: TileAttribution([.openStreetMap])
    )

    /// The layer to draw for the stored switch, or `nil` when it is off.
    static func shown(isOn: Bool) -> TileLayer? {
        isOn ? .hikingRoutes : nil
    }
}
