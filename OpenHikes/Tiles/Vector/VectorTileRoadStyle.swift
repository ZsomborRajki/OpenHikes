//
//  VectorTileRoadStyle.swift
//  OpenHikes
//
//  What the map draws each road, railway and lift as, from the basemap's
//  `roads` layer and what the vector extras add to it. The figures are
//  OpenStreetMap Carto's (`roads.mss`, `aerialways.mss`, `power.mss`). The
//  paths are in `VectorTilePathStyle.swift`.
//

import CoreGraphics

nonisolated extension VectorTileStyle {
    /// A road's look, and its place among the roads of its level: a higher
    /// ``order`` is drawn over a lower.
    struct Road: Sendable {
        let line: Line
        let order: Int
        /// The look before the first zoom ``line`` is drawn at, for the classes
        /// Carto draws in the gray of an unimportant road until then.
        var far: Line?

        func line(at z: Int) -> Line {
            line.width.value(at: z) > 0 ? line : far ?? line
        }
    }

    /// The style of a feature in the `roads` layer, or `nil` for one not drawn
    /// as a road: a pier (``isPier(kind:detail:)``), and every path but a
    /// pedestrian street (``pathTraits(detail:access:)``). Its `service` makes
    /// a service road or a railway a minor one; the basemap keeps none on a
    /// road, so a road's is the extras'.
    static func road(kind: String, detail: String?, service: String? = nil) -> Road? {
        guard !isPier(kind: kind, detail: detail),
              let listed = roads["\(kind)/\(detail ?? "")"] ?? roads["\(kind)/*"]
        else { return nil }
        var road = listed
        if isServiceRoad(kind: kind, detail: detail), let service, minorServices.contains(service) {
            road = Road(line: minorService, order: listed.order)
        }
        if kind == "rail", let service, sidingServices.contains(service), let detail, let siding = sidings[detail] {
            road = Road(line: siding, order: listed.order)
        }
        return road
    }

    /// The basemap's kind for every path, track, flight of steps and pedestrian
    /// street.
    static let pathKind = "path"

    /// Whether the basemap files a road as a service road, which the extras'
    /// `service_roads` layer stands in for. Every `highway=service` has the
    /// detail `service`. A street with a `service` tag of its own has that
    /// tag's value as its detail, `driveway` say, and is drawn as the street it
    /// is.
    static func isServiceRoad(kind: String, detail: String?) -> Bool {
        kind == "minor_road" && detail == "service"
    }

    /// The style of one of the extras' service roads, by its `service`.
    static func serviceRoad(service: String?) -> Road? {
        road(kind: "minor_road", detail: "service", service: service)
    }

    /// The `service` values of a service road Carto draws as a minor one.
    static let minorServices: Set<String> = ["parking_aisle", "driveway", "drive-through"]

    /// The `service` values of a railway's minor trackage: a station's sidings,
    /// a yard, the spur into a works.
    static let sidingServices: Set<String> = ["spur", "siding", "yard"]

    private static let sidings: [String: Line] = [
        "rail": railSiding,
        "tram": tramSiding,
        "light_rail": minorTrackage,
        "funicular": minorTrackage,
        "narrow_gauge": minorTrackage,
        "monorail": minorTrackage,
        "subway": subwaySiding,
    ]

    /// Carto draws a closed path from this zoom, and an open one before it.
    static let closedPathZ = 15

    /// The `access` values that close a way to the public (`carto_int_access`
    /// in Carto's `functions.sql`).
    static let closingAccess: Set<String> = [
        "no", "private", "permit", "agricultural", "forestry", "agricultural;forestry",
    ]

    /// Keyed `kind/kind_detail`, with `kind/*` for every detail not listed, in
    /// the order they are drawn: OpenStreetMap Carto's `z_order`, so the more
    /// important road's surface runs through a junction. The archive gives
    /// every road the same `sort_rank`.
    ///
    /// The archive files a highway it has no kind for as `other`, with the
    /// highway as its detail: of those only the living street is drawn.
    ///
    /// It files every way with a `railway` tag as `rail`, with the tag's value
    /// as its detail, a station's outline and a turntable among them, so only
    /// the details that are track are listed.
    private static let roads: [String: Road] = Dictionary(
        uniqueKeysWithValues: [
            ("ferry/*", ferry),
            ("minor_road/service", service),
            ("major_road/tertiary_link", tertiaryLink),
            ("major_road/secondary_link", secondaryLink),
            ("major_road/primary_link", primaryLink),
            ("major_road/trunk_link", trunkLink),
            ("highway/motorway_link", motorwayLink),
            ("path/pedestrian", pedestrian),
            ("other/living_street", livingStreet),
            // `highway=road`, a road nobody has classed yet.
            ("minor_road/road", service),
            ("minor_road/unclassified", minorRoad),
            ("minor_road/*", minorRoad),
            ("major_road/*", tertiary),
            ("major_road/secondary", secondary),
            ("major_road/primary", primary),
            ("major_road/trunk", trunk),
            ("highway/*", motorway),
            ("aeroway/taxiway", taxiway),
            ("aeroway/runway", runway),
            ("rail/subway", subway),
            ("rail/disused", disusedRailway),
            ("rail/miniature", miniatureRailway),
            ("rail/tram", tram),
            ("rail/light_rail", lightRail),
            ("rail/narrow_gauge", lightRail),
            ("rail/funicular", lightRail),
            ("rail/monorail", lightRail),
            ("rail/preserved", railway),
            ("rail/rail", railway),
            ("aerialway/goods", goodsLift),
            ("aerialway/cable_car", cabinLift),
            ("aerialway/gondola", cabinLift),
            ("aerialway/mixed_lift", cabinLift),
            ("aerialway/*", chairLift),
        ].enumerated().map { order, entry in
            (entry.0, Road(line: entry.1, order: order, far: farRoads[entry.0]))
        }
    )

    // swiftlint:disable no_magic_numbers
    /// Carto's look for a road before it is wide enough for a casing, where its
    /// own pale yellow or white would be lost on the ground.
    private static let farRoads: [String: Line] = [
        "major_road/secondary": Line(color: unimportantRoad, width: ZoomCurve([(9, 1), (10, 1.1)])),
        "major_road/secondary_link": Line(color: unimportantRoad, width: ZoomCurve([(10, 1.1)])),
        "major_road/*": Line(color: unimportantRoad, width: ZoomCurve([(10, 0.7)])),
        "major_road/tertiary_link": Line(color: unimportantRoad, width: ZoomCurve([(10, 0.7)])),
        "minor_road/*": Line(color: unimportantRoad, width: ZoomCurve([(12, 0.5)])),
        "minor_road/unclassified": Line(color: unimportantRoad, width: ZoomCurve([(12, 0.8)])),
        "minor_road/road": Line(color: unimportantRoad, width: ZoomCurve([(10, 1)])),
    ]
    // swiftlint:enable no_magic_numbers
    private static let unimportantRoad = color("#BBBBBB")

    // MARK: Roads being built

    /// A road being built, from the extras' `construction` layer: the color of
    /// the road it is to be, a minor one's in gray, with dashes down it in the
    /// color of its surface (`highway_construction` in `roads.mss`). `nil` for
    /// a kind Carto draws no such line for, and before the zoom it first draws
    /// one.
    static func construction(kind: String?, z: Int, service: String? = nil) -> Line? {
        guard let kind, let listed = constructionClasses[kind] else { return nil }
        let shapes = kind == "service" && service.map(minorServices.contains) == true
            ? minorServiceConstruction
            : listed.shapes
        guard let shape = shapes.last(where: { z >= $0.z }) else { return nil }
        return Line(
            color: listed.color,
            width: ZoomCurve([(z, shape.width)]),
            center: Center(
                color: listed.center,
                width: ZoomCurve([(z, shape.dashes)]),
                dash: [shape.dash / shape.dashes, shape.gap / shape.dashes]
            )
        )
    }

    /// The line's color, its dashes', and its shape from each zoom.
    private struct ConstructionClass {
        let color: CGColor
        var center = VectorTileStyle.color("#FFFFFF")
        let shapes: [ConstructionShape]
    }

    private static let constructionGray = color("#AAAAAA")
    private static let constructionClasses: [String: ConstructionClass] = {
        let major = { (line: Line) in ConstructionClass(color: line.color, shapes: majorConstruction) }
        let minor = ConstructionClass(color: constructionGray, shapes: minorConstruction)
        return [
            "motorway": major(motorway),
            "motorway_link": major(motorway),
            "trunk": major(trunk),
            "trunk_link": major(trunk),
            "primary": major(primary),
            "primary_link": major(primary),
            "secondary": major(secondary),
            "secondary_link": major(secondary),
            "tertiary": ConstructionClass(color: constructionGray, shapes: majorConstruction),
            "tertiary_link": ConstructionClass(color: constructionGray, shapes: majorConstruction),
            "residential": minor,
            "unclassified": minor,
            "living_street": ConstructionClass(
                color: constructionGray,
                center: livingStreet.color,
                shapes: minorConstruction
            ),
            "pedestrian": ConstructionClass(
                color: constructionGray,
                center: pedestrian.color,
                shapes: minorConstruction
            ),
            "service": ConstructionClass(color: constructionGray, shapes: serviceConstruction),
            "road": ConstructionClass(color: constructionGray, center: unpavedRoad, shapes: serviceConstruction),
            "raceway": ConstructionClass(color: constructionGray, center: unpavedRoad, shapes: serviceConstruction),
        ]
    }()
    private static let unpavedRoad = color("#DDDDDD")

    /// From zoom `z`: the line's width, the width of the dashes down it, and
    /// their dash and gap, in pixels.
    private struct ConstructionShape {
        let z: Int
        let width: CGFloat
        let dashes: CGFloat
        let dash: CGFloat
        let gap: CGFloat
    }

    // swiftlint:disable no_magic_numbers
    private static let majorConstruction = [
        ConstructionShape(z: 12, width: 2, dashes: 2, dash: 4, gap: 2),
        ConstructionShape(z: 13, width: 4, dashes: 3.5, dash: 6, gap: 4),
        ConstructionShape(z: 16, width: 8, dashes: 7, dash: 8, gap: 6),
    ]
    private static let minorConstruction = [
        ConstructionShape(z: 14, width: 3, dashes: 2, dash: 6, gap: 4),
        ConstructionShape(z: 15, width: 5, dashes: 3.8, dash: 6, gap: 4),
        ConstructionShape(z: 16, width: 6, dashes: 4.8, dash: 8, gap: 6),
        ConstructionShape(z: 17, width: 8, dashes: 7, dash: 8, gap: 6),
    ]
    /// A service road's and a road's of unknown class.
    private static let serviceConstruction = [
        ConstructionShape(z: 15, width: 2, dashes: 2, dash: 6, gap: 4),
        ConstructionShape(z: 16, width: 3.5, dashes: 2.3, dash: 8, gap: 6),
        ConstructionShape(z: 17, width: 7, dashes: 5.4, dash: 8, gap: 6),
        ConstructionShape(z: 18, width: 8, dashes: 7, dash: 8, gap: 6),
    ]
    /// A driveway's, a parking aisle's and a drive-through's.
    private static let minorServiceConstruction = [
        ConstructionShape(z: 17, width: 3.5, dashes: 1.9, dash: 8, gap: 6),
        ConstructionShape(z: 18, width: 4.75, dashes: 3.15, dash: 8, gap: 6),
        ConstructionShape(z: 19, width: 3.9, dashes: 2.3, dash: 8, gap: 6),
    ]
    // swiftlint:enable no_magic_numbers

    // MARK: Power lines' towers

    /// A tower or a pole of a power line: a square of `side` pixels, a tower's
    /// with a white eye and, from zoom 15, a cross.
    struct PowerPoint: Sendable {
        let color: CGColor
        let side: CGFloat
        let eye: CGFloat
        let hasCross: Bool
    }

    static let powerPointEye = color("#FFFFFF")
    /// How many of the cross's strokes side by side would fill the square.
    static let powerPointCrossShare: CGFloat = 13

    /// The mark of a feature in the extras' `power_points` layer (`power.mss`).
    static func powerPoint(kind: String?, z: Int) -> PowerPoint? {
        switch kind {
        case "tower" where z == towerZ:
            return PowerPoint(color: towerGray, side: 3, eye: 1, hasCross: false)
        case "tower" where z > towerZ:
            // Five sevenths of the tower, as the seven-pixel one's is.
            // swiftlint:disable:next no_magic_numbers
            return PowerPoint(color: towerGray, side: z >= 17 ? 7 : 5, eye: z >= 17 ? 5 : 3.6, hasCross: true)
        case "pole" where z >= poleZ:
            return PowerPoint(color: color("#928F8F"), side: 3, eye: 0, hasCross: false)
        default:
            return nil
        }
    }

    private static let towerZ = 14
    private static let poleZ = 16
    private static let towerGray = color("#868686")
}

// MARK: - The figures

// swiftlint:disable no_magic_numbers
nonisolated private extension VectorTileStyle {
    // Carto holds a width until the next zoom it names one at, so a width it
    // holds is given at both ends: a ``ZoomCurve`` widens between two stops.

    static let motorway = Line(
        color: color("#E892A2"),
        width: ZoomCurve([
            (6, 0.4), (7, 0.8), (8, 1), (9, 1.4), (10, 1.9), (11, 2),
            (12, 3.5), (13, 6), (14, 6), (15, 10), (16, 10), (17, 18), (18, 21), (19, 27),
        ]),
        casing: Casing(color: color("#DC2A67"), side: majorCasing)
    )
    static let trunk = Line(
        color: color("#F9B29C"),
        width: ZoomCurve([
            (6, 0.4), (7, 0.6), (8, 1), (9, 1.4), (10, 1.9), (11, 1.9),
            (12, 3.5), (13, 6), (14, 6), (15, 10), (16, 10), (17, 18), (18, 21), (19, 27),
        ]),
        casing: Casing(color: color("#C84E2F"), side: majorCasing)
    )
    static let primary = Line(
        color: color("#FCD6A4"),
        width: ZoomCurve([
            (8, 1), (9, 1.4), (10, 1.8), (11, 1.8),
            (12, 3.5), (13, 5), (14, 5), (15, 10), (16, 10), (17, 18), (18, 21), (19, 27),
        ]),
        casing: Casing(color: color("#A06B00"), side: majorCasing)
    )
    static let secondary = Line(
        color: color("#F7FABF"),
        width: ZoomCurve([(12, 3.5), (13, 5), (14, 5), (15, 9), (16, 10), (17, 18), (18, 21), (19, 27)]),
        casing: Casing(color: color("#707D05"), side: secondaryCasing)
    )
    /// Tertiary and every other major road.
    static let tertiary = Line(
        color: color("#FFFFFF"),
        width: ZoomCurve([(12, 2.5), (13, 4), (14, 5), (15, 9), (16, 10), (17, 18), (18, 21), (19, 27)]),
        casing: Casing(color: color("#8F8F8F"), side: minorCasing)
    )

    // A link is as wide as its road before zoom 12, and narrower from there.
    static let motorwayLink = link(of: motorway, widths: [(10, 1.9), (11, 2)] + majorLinkWidths)
    static let trunkLink = link(of: trunk, widths: [(10, 1.9), (11, 1.9)] + majorLinkWidths)
    static let primaryLink = link(of: primary, widths: [(10, 1.8), (11, 1.8)] + majorLinkWidths)
    static let secondaryLink = link(
        of: secondary,
        widths: [(12, 1.5), (13, 4), (14, 4), (15, 7), (16, 7), (17, 12), (18, 13), (19, 16)]
    )
    static let tertiaryLink = link(
        of: tertiary,
        widths: [(12, 1.5), (13, 3), (14, 3), (15, 7), (16, 7), (17, 12), (18, 13), (19, 16)]
    )
    static let majorLinkWidths: [(z: Int, value: CGFloat)] = [
        (12, 1.5), (13, 4), (14, 4), (15, 7.8), (16, 7.8), (17, 12), (18, 13), (19, 16),
    ]

    static func link(of road: Line, widths: [(z: Int, value: CGFloat)]) -> Line {
        Line(
            color: road.color,
            width: ZoomCurve(widths),
            casing: road.casing.map { Casing(color: $0.color, side: linkCasing) }
        )
    }

    static let service = Line(
        color: color("#FFFFFF"),
        width: ZoomCurve([(14, 2), (15, 2), (16, 3.5), (17, 7), (18, 8.5), (19, 11)]),
        casing: Casing(color: color("#BBBBBB"), side: serviceCasing)
    )
    /// A driveway's, a parking aisle's and a drive-through's.
    static let minorService = Line(
        color: color("#FFFFFF"),
        width: ZoomCurve([(16, 2), (17, 3.5), (18, 4.75), (19, 5.5)]),
        casing: Casing(color: color("#BBBBBB"), side: serviceCasing)
    )
    static let minorRoad = Line(
        color: color("#FFFFFF"),
        width: ZoomCurve([(13, 2.5), (14, 3), (15, 5), (16, 6), (17, 12), (18, 13), (19, 17)]),
        casing: Casing(color: color("#BBBBBB"), side: minorCasing)
    )
    static let livingStreet = Line(
        color: color("#EDEDED"),
        width: ZoomCurve([(13, 2), (14, 3), (15, 5), (16, 6), (17, 12), (18, 13), (19, 17)]),
        casing: Casing(color: color("#BBBBBB"), side: minorCasing)
    )
    static let pedestrian = Line(
        color: color("#DDDDE8"),
        width: ZoomCurve([(14, 3), (15, 5), (16, 6), (17, 12), (18, 13), (19, 17)]),
        casing: Casing(color: color("#999999"), side: minorCasing)
    )

    /// Carto's `@major-casing-width` and `@major-bridge-casing-width`.
    static let majorCasing = CasingSide(
        ground: ZoomCurve([(12, 0.5), (14, 0.5), (15, 0.7), (16, 0.7), (17, 1)]),
        bridge: ZoomCurve([(12, 0.5), (14, 0.5), (15, 0.75), (16, 0.75), (17, 1)])
    )
    static let secondaryCasing = CasingSide(
        ground: ZoomCurve([(12, 0.3), (13, 0.35), (14, 0.35), (15, 0.7), (16, 0.7), (17, 1)]),
        bridge: ZoomCurve([(12, 0.1), (13, 0.5), (14, 0.6), (15, 0.75), (16, 0.75), (17, 1)])
    )
    /// Carto's `@casing-width` and `@bridge-casing-width`.
    static let minorCasing = CasingSide(
        ground: ZoomCurve([(12, 0.3), (13, 0.5), (14, 0.55), (15, 0.6), (16, 0.6), (17, 0.8)]),
        bridge: minorBridgeCasing
    )
    /// The same, held from zoom 13 to 14 for a link and from 14 to 15 for a
    /// service road, which Carto gives no width of their own at the second.
    static let linkCasing = CasingSide(
        ground: ZoomCurve([(12, 0.3), (13, 0.5), (14, 0.5), (15, 0.6), (16, 0.6), (17, 0.8)]),
        bridge: minorBridgeCasing
    )
    static let serviceCasing = CasingSide(
        ground: ZoomCurve([(14, 0.55), (15, 0.55), (16, 0.6), (17, 0.8)]),
        bridge: ZoomCurve([(14, 0.5), (15, 0.5), (16, 0.75), (17, 0.8)])
    )
    static let minorBridgeCasing = ZoomCurve([
        (12, 0.1), (13, 0.5), (14, 0.5), (15, 0.75), (16, 0.75), (17, 0.8),
    ])

    static let subway = Line(color: color("#999999"), width: ZoomCurve([(12, 0.5), (16, 1)]), alpha: 0.5)
    /// A gray line with white dashes down it from zoom 12, a thin gray one
    /// before.
    static let railway = Line(
        color: color("#707070"),
        width: ZoomCurve([(10, 0.5), (11, 1), (12, 2), (13, 3), (17, 3), (18, 4)]),
        center: Center(
            color: color("#FFFFFF"),
            width: ZoomCurve([(12, 0.75), (13, 1), (17, 1), (18, 2)]),
            dash: [8, 8]
        )
    )
    static let tram = Line(color: color("#6E6E6E"), width: ZoomCurve([(12, 0.75), (14, 1), (17, 2)]))
    static let railSiding = Line(
        color: color("#AAAAAA"),
        width: ZoomCurve([(13, 2), (17, 2), (18, 3)]),
        center: Center(
            color: color("#FFFFFF"),
            width: ZoomCurve([(13, 0.8), (17, 0.8), (18, 1)]),
            dash: [10, 10]
        )
    )
    static let minorTrackageWidth = ZoomCurve([(14, 0.5), (16, 0.5), (17, 1), (18, 1.5), (19, 2)])
    static let minorTrackage = Line(color: color("#6E6E6E"), width: minorTrackageWidth)
    static let tramSiding = Line(
        color: color("#6E6E6E"),
        width: ZoomCurve([(15, 0.5), (16, 0.5), (17, 1), (18, 1.5), (19, 2)])
    )
    static let subwaySiding = Line(
        color: color("#999999"),
        width: ZoomCurve([(14, 0.75), (16, 0.75), (17, 1), (18, 1.5), (19, 2)])
    )
    static let disusedRailway = Line(color: color("#AAAAAA"), width: ZoomCurve([(15, 2)]), dash: [1, 2])
    static let ferry = Line(color: color("#6666FF"), width: ZoomCurve([(8, 0.5), (12, 1), (16, 2)]), dash: [6, 4])

    /// Carto's `#aeroways`.
    static let aerowayFill = color("#BBBBCC")
    static let runway = Line(
        color: aerowayFill,
        width: ZoomCurve([(11, 2), (12, 4), (13, 6), (14, 12), (15, 18), (16, 24)])
    )
    static let taxiway = Line(
        color: aerowayFill,
        width: ZoomCurve([(11, 1), (12, 1), (13, 2), (14, 4), (15, 6), (16, 8)])
    )

    static let lightRail = Line(color: color("#666666"), width: ZoomCurve([(10, 0.75), (12, 1), (13, 2)]))
    static let miniatureRailway = Line(color: color("#999999"), width: ZoomCurve([(15, 1), (17, 2)]))

    /// Carto's lifts (`aerialways.mss`), each a thin gray line with marks along
    /// it: dots for the cabins of a cable car or a gondola, long marks for a
    /// goods lift, and ticks for the chairs and bars of every other kind.
    static let liftGray = color("#808080")
    static let liftInk = color("#000000")
    static let liftWidth = ZoomCurve([(12, 1)])
    /// Carto's dash and gap for each, in pixels, which a mark's own width
    /// divides into the multiples of it a ``Center`` is given.
    static let cabinDash: (dot: CGFloat, gap: CGFloat, width: CGFloat) = (0.4, 13, 3)
    static let goodsDash: (mark: CGFloat, gap: CGFloat, width: CGFloat) = (6, 25, 3.5)
    static let chairDash: (tick: CGFloat, gap: CGFloat, width: CGFloat) = (1, 30, 4)
    static let cabinLift = Line(
        color: liftGray,
        width: liftWidth,
        center: Center(
            color: liftInk,
            width: ZoomCurve([(12, cabinDash.width)]),
            dash: [cabinDash.dot / cabinDash.width, cabinDash.gap / cabinDash.width],
            cap: .round
        )
    )
    static let goodsLift = Line(
        color: liftGray,
        width: liftWidth,
        center: Center(
            color: color("#707070"),
            width: ZoomCurve([(12, goodsDash.width)]),
            dash: [goodsDash.mark / goodsDash.width, goodsDash.gap / goodsDash.width]
        )
    )
    static let chairLift = Line(
        color: liftGray,
        width: liftWidth,
        center: Center(
            color: liftInk,
            width: ZoomCurve([(12, chairDash.width)]),
            dash: [chairDash.tick / chairDash.width, chairDash.gap / chairDash.width]
        )
    )
}
// swiftlint:enable no_magic_numbers
