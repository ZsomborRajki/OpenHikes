//
//  VectorTileTerrainPalette.swift
//  OpenHikes
//
//  OpenHikes Terrain's colors: the light map's, with the ground lightened so
//  that the relief's light and shadow are what is seen of it
//  (``ReliefShading``). The left of each pair is Carto's, as the style
//  spells it, and is only ever a name here; the right is this map's own.
//
//  What the colors are chosen by:
//  - The shading darkens a slope by as much as three fifths and lightens
//    one towards white. Carto's wood is a mid green, which a shadow turns
//    to mud and no light can lift; this map's is pale, so a shaded wood is
//    still a green and a lit one is nearly the paper.
//  - Open ground, the land, a meadow, a field, is paler still and close to
//    one color, so a valley floor is one quiet surface the mountains stand
//    out of.
//  - Rock, scree and ice keep off green, so the ground above the trees
//    still reads as bare.
//  - Everything that is not ground is Carto's: the water, the roads, the
//    names, the icons. Any color not listed is drawn as Carto has it.
//

nonisolated extension VectorTilePalette {
    /// OpenHikes Terrain's.
    static let terrain = Self(
        name: "terrain",
        isDark: false,
        shared: [],
        roles: [.fill: VectorTileTerrainPalette.fills],
        otherwise: { rgb, _ in rgb }
    )
}

nonisolated enum VectorTileTerrainPalette {
    typealias Pair = (carto: String, own: String)

    /// The ground and what grows on it.
    static let fills: [Pair] = [
        ("#F2EFE9", "#F4F3EC"), // land
        ("#ADD19E", "#CFE4C3"), // forest, wood
        ("#CDEBB0", "#E3F0D2"), // grass, meadow
        ("#EEF0D5", "#F1F2E2"), // farmland
        ("#C8D7AB", "#DCE6C8"), // scrub
        ("#D6D99F", "#E4E6C4"), // heath
        ("#EEE5DC", "#EEE9E3"), // bare rock, scree
        ("#DDECEC", "#E6F1F1"), // a glacier
        ("#C8FACC", "#DBF5DC"), // a park
        ("#AEDFA3", "#D2EAC8"), // an orchard, a vineyard
        ("#E0DFDF", "#E9E8E6"), // residential, built-up land
    ]
}
