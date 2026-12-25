//
//  VectorTileStyle.swift
//  OpenHikes
//
//  What the map draws each kind of thing in the Protomaps basemap and the
//  vector extras as. The kinds are Protomaps' (`kind` and `kind_detail` on each
//  feature), and the extras name theirs the same way; the colors and figures
//  are OpenStreetMap Carto's, which is CC0.
//
//  Widths are in the pixels of a 256-pixel tile, which ``VectorTileRasterizer``
//  scales to the size it draws at.
//
//  The roads, railways and lifts are in `VectorTileRoadStyle.swift`, the paths
//  in `VectorTilePathStyle.swift`, and the names in ``VectorTileLabelStyle``.
//

import CoreGraphics

nonisolated enum VectorTileStyle {
    static let ocean = color("#AAD3DF")
    static let land = color("#F2EFE9")
    static let water = color("#AAD3DF")
    static let building = color("#D9D0C9")
    static let buildingOutline = color("#C4B6AB")
    static let cliff = color("#999999")
    static let park = color("#C8FACC")
    static let dam = color("#ADADAD")

    /// Buildings are drawn from this zoom, and outlined from
    /// ``outlinedBuildingZ``.
    static let buildingZ = 14
    static let outlinedBuildingZ = 15
    /// The archive's kind for a part of a building, not drawn: Carto draws the
    /// building it is part of whole.
    static let buildingPartKind = "building_part"
    /// Landcover is the archive's low-zoom picture of the ground; landuse
    /// takes over above it.
    static let deepestLandcoverZ = 7
    /// The basemap's kinds for a wetland, in `landuse`, and for a reef, which
    /// it files as water.
    static let wetlandKind = "wetland"
    static let reefKind = "reef"
    /// Carto fills a park from this zoom, and a dam from ``damZ``.
    static let parkZ = 10
    static let damZ = 13

    static let landcoverFills = fills([
        (["forest"], "#ADD19E"),
        (["grassland"], "#CDEBB0"),
        (["farmland"], "#EEF0D5"),
        (["scrub"], "#C8D7AB"),
        (["glacier"], "#DDECEC"),
        (["barren"], "#EEE5DC"),
        (["urban_area"], "#E0DFDF"),
    ])

    /// The fill of each kind in the `landuse` layer. Four are not among them.
    /// The basemap files most national parks as a park, so the parks filled are
    /// the vector extras' own (``park``). Carto fills a wetland by its kind
    /// (``wetlandFill(detail:)``), lays mud over the water (``mud``), and tints
    /// military land over whatever is there (``restricted(kind:z:)``).
    static let landuseFills = fills([
        (["forest", "wood"], "#ADD19E"),
        (["grass", "meadow", "grassland", "village_green", "garden"], "#CDEBB0"),
        (["scrub"], "#C8D7AB"),
        (["heath"], "#D6D99F"),
        (["farmland", "greenhouse_horticulture"], "#EEF0D5"),
        (["farmyard"], "#F5DCBA"),
        (["orchard", "vineyard", "plant_nursery"], "#AEDFA3"),
        (["allotments"], "#C9E1BF"),
        (["residential"], "#E0DFDF"),
        (["commercial"], "#F2DAD9"),
        (["retail"], "#FFD6D1"),
        (["industrial", "railway", "works", "wastewater_plant", "water_works"], "#EBDBE8"),
        (["power"], "#E3CBDF"),
        (["cemetery", "grave_yard"], "#AACBAF"),
        (["hospital", "school", "university", "college", "kindergarten"], "#FFFFE5"),
        (["pitch", "track"], "#88E0BE"),
        (["playground", "stadium", "sports_centre", "fitness_station", "fitness_centre", "water_park"], "#DFFCE2"), // swiftlint:disable:this american_spelling_in_copy line_length
        (["recreation_ground", "dog_park"], "#DFFCE2"),
        (["golf_course", "miniature_golf", "camp_site", "caravan_site", "picnic_site"], "#DEF6C0"),
        (["pedestrian", "platform"], "#DDDDE8"),
        (["parking"], "#EEEEEE"),
        (["garages"], "#DFDDCE"),
        (["aerodrome"], "#E9E7E2"),
        (["apron"], "#DADAE0"),
        (["rest_area"], "#EFC8C8"),
        (["religious"], "#D0D0D0"),
        (["beach", "shoal"], "#FFF1BA"),
        (["sand"], "#F5E9C6"),
        (["bare_rock", "scree", "shingle"], "#EEE5DC"),
        (["glacier", "ice_rink"], "#DDECEC"),
        (["salt_pond"], "#AAD3DF"),
        (["quarry"], "#C5C3C3"),
        (["landfill"], "#B6B592"),
        (["construction", "brownfield"], "#C7C7B4"),
    ])

    /// The kinds that say what grows or lies on the ground, where the others
    /// say what it is used for.
    static let naturalGround: Set<String> = [
        "forest", "wood", "grass", "meadow", "grassland", "scrub", "heath", wetlandKind,
        "beach", "shoal", "sand", "bare_rock", "scree", "shingle", glacierKind,
    ]

    // swiftlint:disable no_magic_numbers
    /// How wide each kind of waterway is drawn, by zoom (`water.mss`): a ditch
    /// or a drain as a stream to zoom 14, and narrower than one past it. Before
    /// zoom 12 Carto draws the rivers and nothing else.
    static let waterLineWidths: [String: ZoomCurve] = {
        let wide: [(z: Int, value: CGFloat)] = [(8, 0.7), (9, 1.2), (10, 1.5), (11, 1.5)]
        let narrow: [(z: Int, value: CGFloat)] = [(12, 0.8), (13, 1.4), (14, 2), (15, 2.5), (16, 3), (17, 3.5), (18, 4)]
        let deep: [(z: Int, value: CGFloat)] = [(12, 2.3), (13, 3), (14, 4.5), (15, 6), (16, 8), (17, 10), (18, 12)]
        let ditch = ZoomCurve(narrow.prefix(3) + [(16, 2), (17, 3)])
        let canal = ZoomCurve(narrow.map { (z: $0.z, value: $0.value * 1.4) })
        return [
            "river": ZoomCurve(wide + deep),
            "canal": canal,
            "stream": ZoomCurve(narrow),
            "drain": ditch,
            "ditch": ditch,
        ]
    }()

    /// A waterway through a tunnel or a culvert, as Carto draws one
    /// (`water.mss`): a pale line `outer` pixels wide, the water broken into
    /// dashes over it, and a pale line `inner` wide down the middle, which
    /// leaves the dashes as an edge either side. `nil` before the zoom Carto
    /// first draws one at.
    static func waterTunnel(kind: String, z: Int) -> (outer: CGFloat, inner: CGFloat)? {
        guard let width = waterLineWidths[kind]?.value(at: z), width > 0 else { return nil }
        if kind == "river" {
            guard z >= riverTunnelZ else { return nil }
            let inset: CGFloat = switch z {
            case riverTunnelZ: tunnelStep
            case riverTunnelZ + 1: 2
            case 18...: 4
            default: 3
            }
            return (width, max(width - inset, 0))
        }
        guard z >= streamTunnelZ else { return nil }
        let inset: CGFloat = switch z {
        case streamTunnelZ: 0.5
        case streamTunnelZ + 1: 1
        default: tunnelStep
        }
        return (width + (z == streamTunnelZ + 1 ? tunnelStep : 1), max(width - inset, 0))
    }

    static let waterTunnelFill = color("#F3F7F7")
    static let waterTunnelDash: [CGFloat] = [4, 2]
    /// How long the pieces are that a waterway is judged in for whether it runs
    /// along a culvert, in pixels: short, as a culvert under a road is.
    static let waterTunnelPiece: CGFloat = 1
    private static let riverTunnelZ = 12
    private static let streamTunnelZ = 14
    private static let tunnelStep: CGFloat = 1.5

    /// A glacier's edge (`water.mss`): broken, and half as wide again, from
    /// ``brokenGlacierEdgeZ``.
    static let glacierKind = "glacier"
    static let glacierEdge = color("#99CCFF")
    static let glacierEdgeZ = 5
    static let brokenGlacierEdgeZ = 10
    static let brokenGlacierEdgeWidth: CGFloat = 1.5
    static let glacierEdgeDash: [CGFloat] = [4, 2]

    /// The pale glow Carto draws under a narrow waterway, which keeps a stream
    /// readable through a wood. `nil` for a river, and outside the zooms Carto
    /// draws it at.
    static func waterGlow(kind: String, z: Int) -> Line? {
        let deepest = kind == "canal" ? 14 : 17
        guard glowing.contains(kind), z >= 13, z <= deepest, let width = waterLineWidths[kind]?.value(at: z) else {
            return nil
        }
        let alpha: CGFloat = switch z {
        case 13: 0.7
        case 14, 15: 0.85
        case 16: 0.75
        default: 0.6
        }
        return Line(
            color: color("#FFFFFF"),
            width: ZoomCurve([(z, width + 0.6)]),
            alpha: kind == "canal" ? 0.85 : alpha
        )
    }

    private static let glowing: Set<String> = ["stream", "ditch", "drain", "canal"]

    static let cliffWidth = ZoomCurve([(13, 0.5), (16, 1), (20, 2)])

    /// The fill of a wetland whose `wetland` tag is `detail`. One of a kind
    /// Carto does not fill has only its marks (``VectorTilePatterns``), and a
    /// tidal flat is mud.
    static func wetlandFill(detail: String?) -> CGColor? {
        detail.flatMap { wetlandGround[$0] }.flatMap { landuseFills[$0] }
    }

    private static let wetlandGround: [String: String] = [
        "swamp": "wood",
        "mangrove": "scrub",
        "bog": "heath", "string_bog": "heath",
        "reedbed": "grass", "wet_meadow": "grass", "fen": "grass", "saltmarsh": "grass", "marsh": "grass",
    ]

    /// Mud and tidal flats, which Carto tints after the water is drawn: most
    /// lie in the sea, which would cover a fill drawn with the ground.
    static let mud = color("#CBB19A", alpha: 0.3)
    static let mudZ = 9
    // swiftlint:enable no_magic_numbers

    /// Whether an area of `kind` in the `landuse` layer is mud, a wetland the
    /// extras say is a tidal flat included.
    static func isMud(kind: String, detail: String?) -> Bool {
        kind == "mud" || (kind == wetlandKind && detail == "tidalflat")
    }

    /// A pier, in the land's color over the water it stands in
    /// (`water-features.mss`). The archive files an area under `landuse` and a
    /// line under `roads` as a path, from zoom 13.
    static let pierZ = 12
    static let pierKind = "pier"
    static let pier = Line(color: land, width: ZoomCurve([(12, 0.5), (13, 1), (14, 1), (15, 2), (16, 2), (17, 4)]))

    /// A bridge mapped as an area (`buildings.mss`), which the extras file
    /// under `landuse`. The basemap files it as a pedestrian square, which this
    /// is drawn over.
    static let bridgeKind = "bridge"
    static let bridgeArea = color("#B8B8B8")

    static func isPier(kind: String?, detail: String?) -> Bool {
        kind == "path" && detail == pierKind
    }

    // MARK: Lines

    struct Line: Sendable {
        let color: CGColor
        /// The whole width: ``casing`` lies inside it.
        let width: ZoomCurve
        var casing: Casing?
        /// Dash and gap lengths as multiples of the line's width, so a dash
        /// keeps its shape as the line widens. Empty for solid.
        var dash: [CGFloat] = []
        var alpha: CGFloat = 1
        /// Drawn down the middle of the line, straight after it.
        var center: Center?
    }

    /// The edge along each side of a road.
    struct Casing: Sendable {
        let color: CGColor
        let side: CasingSide
    }

    /// How wide one side of a casing is: Carto's differs a little on a bridge.
    struct CasingSide: Sendable {
        let ground: ZoomCurve
        let bridge: ZoomCurve
    }

    struct Center: Sendable {
        let color: CGColor
        let width: ZoomCurve
        /// As ``Line/dash``: multiples of the center's own width.
        var dash: [CGFloat] = []
        /// How each dash ends: round for a lift's cabins, which Carto draws as
        /// dots.
        var cap: CGLineCap = .butt
    }

    /// The style of a feature in the vector extras' `barriers` layer.
    static func barrier(kind: String?) -> Line {
        switch kind {
        case "hedge": hedge
        case "city_wall": cityWall
        default: barrierLine
        }
    }

    /// The style of a feature in the `boundaries` layer, or `nil` for one not
    /// drawn. A disputed line is dotted whatever its level.
    static func boundary(kind: String, disputed: Bool) -> Line? {
        guard var line = boundaries[kind] else { return nil }
        if disputed { line.dash = [2, 2] }
        return line
    }

    private static let boundaries: [String: Line] = [
        "country": country,
        "region": region,
        "county": localBoundary,
        "locality": localBoundary,
    ]

    static func color(_ hex: String, alpha: CGFloat = 1) -> CGColor {
        let opaque = HikingRoutesStyle.color(hex)
        return alpha < 1 ? opaque.copy(alpha: alpha) ?? opaque : opaque
    }

    private static func fills(_ entries: [(kinds: [String], hex: String)]) -> [String: CGColor] {
        var fills: [String: CGColor] = [:]
        for entry in entries {
            for kind in entry.kinds { fills[kind] = color(entry.hex) }
        }
        return fills
    }
}

// MARK: - The vector extras' own layers

// swiftlint:disable no_magic_numbers
nonisolated extension VectorTileStyle {
    /// The border of a protected area (`admin.mss`): a thin line along it and,
    /// from zoom 10, a wide pale band just inside it.
    struct ProtectedBorder: Sendable {
        let color: CGColor
        let line: ZoomCurve
        let band: ZoomCurve
        /// Carto's is fainter once the band joins the line.
        let alpha: ZoomCurve
    }

    static let protectedAreaZ = 8
    /// The colors of a protected area's border and of its name, and of
    /// aboriginal lands'.
    static let protectedArea = color("#008000")
    static let aboriginalLands = color("#82643A")

    static func protectedBorder(kind: String?) -> ProtectedBorder {
        ProtectedBorder(
            color: kind == VectorTileLineLabels.aboriginalLandsKind ? aboriginalLands : protectedArea,
            line: ZoomCurve([(8, 1.2), (9, 1.5), (10, 1.8), (11, 1.8), (12, 2)]),
            band: ZoomCurve([(10, 3.6), (11, 3.6), (12, 4), (13, 4), (14, 6)]),
            alpha: ZoomCurve([(8, 0.25), (9, 0.25), (10, 0.15)])
        )
    }

    /// The style of a feature in the extras' `power` layer (`power.mss`).
    static func powerLine(kind: String?) -> Line {
        kind == "minor_line" ? minorPowerLine : majorPowerLine
    }

    /// The style of a feature in the extras' `dams` layer: a dam, a weir or a
    /// lock gate mapped as a line (`water-features.mss`).
    static func waterBarrier(kind: String?) -> Line {
        switch kind {
        case "weir": weir
        case "lock_gate": lockGate
        default: damLine
        }
    }

    /// A breakwater or a groyne: an area filled, or a line stroked, in one gray
    /// (`water-features.mss`).
    static let breakwater = Line(
        color: color("#AAAAAA"),
        width: ZoomCurve([(12, 1), (13, 2), (15, 2), (16, 4)])
    )

    /// The line of a feature in the extras' `ridges` layer, where Carto's dots
    /// for one (``VectorTilePatterns/ridge(kind:z:)``) are not to be had.
    static func ridge(kind: String?) -> Line {
        kind == "arete" ? arete : ridgeLine
    }

    static let ridgeZ = 14

    /// Military land or a danger area, as Carto's `landuse-overlay` marks one
    /// over the ground and the buildings on it: a faint tint, a hatch
    /// (``VectorTilePatterns/hatch(kind:)``) and a line just inside its edge.
    struct Restricted: Sendable {
        let tint: CGColor
        let line: Line
    }

    /// How an area of `kind` in the `landuse` layer is marked as closed to the
    /// public at zoom `z`, or `nil` for any other kind and below the zoom Carto
    /// first marks it.
    static func restricted(kind: String, z: Int) -> Restricted? {
        if kind == dangerAreaKind { return z >= dangerAreaZ ? dangerArea : nil }
        return militaryKinds.contains(kind) && z >= militaryZ ? military : nil
    }

    /// A line cut through a forest (`landcover-line`).
    static let cutline = Line(
        color: color("#CDEBB0"),
        width: ZoomCurve([(14, 3), (15, 3), (16, 6), (17, 6), (18, 12)])
    )

    /// Trees (`#trees`): a row as a line and a tree as a dot of the same width,
    /// all at ``treeOpacity``, and from zoom 18 each tree's trunk.
    static let treeZ = 16
    static let treeCanopy = color("#90C17B")
    static let treeOpacity: CGFloat = 0.6
    static let treeWidth = ZoomCurve([(16, 2.5), (17, 5), (18, 10), (19, 15), (20, 30)])
    static let treeTrunk = color("#6B8D5E", alpha: VectorTilePatterns.woodOpacity)
    static let treeTrunkWidth = ZoomCurve([(18, 2), (19, 3), (20, 6)])

    /// How Carto breaks a waterway that is not always there (`water.mss`): a
    /// dash and the gap after it, in the pixels of a 256-pixel tile.
    static func intermittentDash(z: Int) -> (dash: CGFloat, gap: CGFloat) {
        z >= intermittentDeepZ ? (dash: 4, gap: 3) : (dash: 8, gap: 4)
    }

    static func intermittentPeriod(z: Int) -> CGFloat {
        let (dash, gap) = intermittentDash(z: z)
        return dash + gap
    }

    /// How much wider than a waterway the gaps rubbed out of it are: the
    /// basemap's line is not to the pixel where the extras' is.
    static let intermittentMargin: CGFloat = 2
}

// MARK: - The figures

nonisolated private extension VectorTileStyle {
    static let barrierInk = color("#444444")
    static let barrierLine = Line(color: barrierInk, width: ZoomCurve([(16, 0.4)]))
    static let hedge = Line(
        color: color("#ADD19E"),
        width: ZoomCurve([(16, 1.5), (17, 2), (18, 3), (19, 4), (20, 5)])
    )
    /// Carto's `lighten(#444, 30%)`.
    static let cityWall = Line(
        color: color("#919191"),
        width: ZoomCurve([(15, 1), (16, 1.5), (17, 2), (18, 3), (19, 4)]),
        center: Center(color: barrierInk, width: ZoomCurve([(17, 0.4)]))
    )

    static let boundaryPurple = color("#8D618B")
    static let boundaryInk = color("#845283")
    /// A country's border (`admin.mss`): a pale band, and from zoom 8 a darker
    /// broken line down its middle. The band's width is Carto's at zooms 4, 8
    /// and 14, and within a few tenths of it between.
    static let country = Line(
        color: boundaryPurple,
        width: ZoomCurve([(2, 0.5), (4, 1.2), (8, 3), (14, 8)]),
        alpha: 0.5,
        center: Center(
            color: boundaryInk,
            width: ZoomCurve([(8, 0.6), (10, 1), (14, 1.8)]),
            dash: [16, 1, 4, 1]
        )
    )
    static let region = Line(
        color: boundaryPurple,
        width: ZoomCurve([(4, 0.4), (8, 1), (10, 2), (14, 4)]),
        alpha: 0.5,
        center: Center(
            color: boundaryInk,
            width: ZoomCurve([(10, 0.6), (12, 1), (14, 1.4)]),
            dash: [12, 3, 2, 3, 2, 3]
        )
    )
    static let localBoundary = Line(
        color: boundaryPurple,
        width: ZoomCurve([(10, 0.5), (14, 0.75)]),
        dash: [2, 2],
        alpha: 0.25
    )

    static let powerGray = color("#888888")
    static let majorPowerLine = Line(
        color: powerGray,
        width: ZoomCurve([(14, 0.5), (15, 0.6), (16, 0.7), (17, 0.7), (18, 1), (19, 1.2)])
    )
    static let minorPowerLine = Line(
        color: powerGray,
        width: ZoomCurve([(16, 0.3), (17, 0.4), (18, 0.5)])
    )

    static let damInk = color("#444444")
    static let damLine = Line(
        color: damInk,
        width: ZoomCurve([(13, 1.6), (14, 2), (15, 2.6), (16, 4)]),
        center: Center(color: dam, width: ZoomCurve([(15, 1), (16, 2)]))
    )
    static let weirGray = color("#AAAAAA")
    static let weir = Line(color: weirGray, width: ZoomCurve([(13, 2)]), dash: [1, 1])
    static let lockGate = Line(color: weirGray, width: ZoomCurve([(13, 2), (17, 3)]))

    static let militaryKinds: Set<String> = ["military", "naval_base", "airfield"]
    static let dangerAreaKind = "danger_area"
    static let militaryZ = 8
    static let dangerAreaZ = 9
    static let militaryRed = "#FF5555"
    static let military = Restricted(
        tint: color(militaryRed, alpha: 0.08),
        line: Line(color: color(militaryRed), width: ZoomCurve([(8, 1), (14, 1), (15, 2)]), alpha: 0.24)
    )
    static let dangerArea = Restricted(
        tint: color(militaryRed, alpha: 0.1),
        line: Line(color: color(militaryRed), width: ZoomCurve([(9, 2)]), alpha: 0.2)
    )

    static let intermittentDeepZ = 12

    static let ridgeWidth = ZoomCurve([(14, 0.75), (16, 1), (20, 2)])
    static let ridgeLine = Line(color: cliff, width: ridgeWidth, dash: [2, 3])
    static let arete = Line(color: cliff, width: ridgeWidth)
}
// swiftlint:enable no_magic_numbers

/// A size given at a few zooms: none below the first, each zoom between two
/// stops in proportion on a doubling scale, and the last stop's past it.
nonisolated struct ZoomCurve: Sendable {
    private let stops: [(z: Int, value: CGFloat)]

    init(_ stops: [(z: Int, value: CGFloat)]) {
        self.stops = stops
    }

    func value(at z: Int) -> CGFloat {
        guard let first = stops.first, let last = stops.last, z >= first.z else { return 0 }
        guard z < last.z else { return last.value }
        guard let upper = stops.firstIndex(where: { $0.z > z }), upper > 0 else { return first.value }
        let low = stops[upper - 1]
        let high = stops[upper]
        let fraction = CGFloat(z - low.z) / CGFloat(high.z - low.z)
        return low.value * pow(high.value / low.value, fraction)
    }
}
