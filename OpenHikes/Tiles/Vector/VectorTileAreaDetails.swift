//
//  VectorTileAreaDetails.swift
//  OpenHikes
//
//  What the vector extras say of an area the basemap has: a wood's leaves, a
//  wetland's kind, a beach's surface, a cemetery's religion, which
//  OpenStreetMap Carto picks the area's symbols by and the basemap drops. The
//  extras' `area_details` layer gives the basemap's id for the area with the
//  tag's value as its `kind_detail`; its own shape only carries the id to this
//  tile and is never drawn.
//
//  An area the extras say nothing of, as on a tile without them, is drawn as
//  Carto draws one with no such tag.
//

import Foundation

/// The details of one tile's areas, by the basemap's id for each.
nonisolated struct VectorTileAreaDetails: Sendable {
    static let layerName = "area_details"
    /// The basemap's kind for a mapped forest, and for the boundary of an
    /// administered one.
    static let forestKind = "forest"

    private let details: [UInt64: String]
    /// The areas the extras outline as protected, by the basemap's id for
    /// each.
    private let protected: Set<UInt64>

    init(_ tile: MapboxVectorTile) {
        var found: [UInt64: String] = [:]
        for feature in tile.layers[Self.layerName]?.features ?? [] {
            guard let id = feature.id, let detail = feature.string("kind_detail") else { continue }
            found[id] = detail
        }
        details = found
        protected = Set(
            (tile.layers[VectorTileRasterizer.protectedAreasLayer]?.features ?? [])
                .compactMap { $0.id.flatMap(Self.basemapID(ofExtras:)) }
        )
    }

    /// The detail of `feature`: its own `kind_detail`, or what the extras say
    /// of the area with its id.
    func detail(of feature: MapboxVectorTile.Feature) -> String? {
        feature.string("kind_detail") ?? feature.id.flatMap { details[$0] }
    }

    /// Whether `feature` is the boundary of a protected area that the basemap
    /// files as a forest, as it does a National Forest's. Carto draws such a
    /// boundary as a border and nothing more, so it is not filled and given no
    /// trees.
    func isBoundary(_ feature: MapboxVectorTile.Feature) -> Bool {
        guard !feature.isFromExtras, feature.string("kind") == Self.forestKind, let id = feature.id else {
            return false
        }
        return protected.contains(id)
    }

    /// The basemap's id for the element one of the extras' features was cut
    /// from, where the extras' schema gives the feature no id of its own.
    /// Planetiler then gives it the element's OpenStreetMap id times ten,
    /// plus 1 for a node, 2 for a way and 3 for a relation; the basemap
    /// gives the element the same id with the 1, 2 or 3 written above it.
    static func basemapID(ofExtras id: UInt64) -> UInt64? {
        let (element, type) = id.quotientAndRemainder(dividingBy: 10)
        guard (1...3).contains(type), element < 1 << elementTypeShift else { return nil }
        return type << elementTypeShift | element
    }

    /// The bit the basemap writes an element's type from.
    private static let elementTypeShift: UInt64 = 44
}
