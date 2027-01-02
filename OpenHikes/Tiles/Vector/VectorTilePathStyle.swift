//
//  VectorTilePathStyle.swift
//  OpenHikes
//
//  What the map draws a path, a cycleway, a bridleway, a track and a flight of
//  steps as: OpenStreetMap Carto's figures (`roads.mss`), in the pixels of a
//  256-pixel tile. A track's grade is told by how broken its line is, a path's
//  surface by its dashes, and a way closed to those it is for by a paler color.
//  From zoom 15 a pale band under each keeps it readable through a wood or
//  across scree.
//
//  A path is a step function of the zoom in Carto, and its dashes are in pixels
//  whatever its width, so neither is a ``ZoomCurve`` or a ``Line``.
//
//  What a path is comes from the vector extras' `paths` layer, because the
//  basemap keeps no track's grade, no surface and not whom a way is for. A tile
//  without extras says what the basemap can (``pathTraits(detail:access:)``).
//

import CoreGraphics

nonisolated extension VectorTileStyle {
    /// What a path is, as Carto files it (`carto_path_type`): a `highway=path`
    /// designated for bicycles is a cycleway, and one for horses a bridleway. A
    /// footway and a plain path are drawn alike.
    enum PathKind: String, Sendable, CaseIterable {
        case footway = "footway"
        case cycleway = "cycleway"
        case bridleway = "bridleway"
        case track = "track"
        case steps = "steps"
    }

    /// A way's surface as Carto reads it (`carto_highway_int_surface`).
    enum PathSurface: String, Sendable {
        case paved = "paved"
        case unpaved = "unpaved"
    }

    struct PathTraits: Sendable, Equatable {
        var kind: PathKind
        /// `nil` for a surface nobody mapped, or one Carto does not know.
        var surface: PathSurface?
        /// A track's grade, 1 for the firmest to 5, or `nil` for none mapped.
        var grade: Int?
        /// Whether it is closed to those it is for.
        var isClosed = false
    }

    /// How a path is drawn at one zoom.
    struct PathLook: Sendable, Equatable {
        let color: CGColor
        let width: CGFloat
        /// Dash and gap lengths in pixels; empty for an unbroken line.
        let dash: [CGFloat]
        let cap: CGLineCap
        let alpha: CGFloat
        /// How wide the pale band under it is: under an open stretch from
        /// ``pathBandZ``, and under a bridge or through a tunnel at every zoom,
        /// inside the casing.
        let bandWidth: CGFloat

        /// The casing round a bridge's band, and round a tunnel's.
        var bridgeCasingWidth: CGFloat { bandWidth + 2 * VectorTileStyle.pathBridgeCasing }
        var tunnelCasingWidth: CGFloat { bandWidth + 2 * VectorTileStyle.pathTunnelCasing }
    }

    static let pathBandZ = 15
    /// How much of the ground the band lets through.
    static let pathBandAlpha: CGFloat = 0.4
    static let pathBand = color("#FFFFFF")
    static let pathBridgeCasingColor = color("#000000")
    static let pathTunnelCasingColor = color("#808080")
    static let pathTunnelCasingDash: [CGFloat] = [4, 2]
    /// Each side of the casing of a path's bridge, and of its tunnel.
    static let pathBridgeCasing: CGFloat = 0.5
    static let pathTunnelCasing: CGFloat = 1
    static let pathBridgeZ = 14

    /// The look of a path with `traits` at zoom `z`, or `nil` where Carto does
    /// not draw it yet.
    static func path(_ traits: PathTraits, z: Int, palette: VectorTilePalette = .carto) -> PathLook? {
        let figures = PathFigures.of(traits.kind)
        guard z >= (traits.isClosed ? max(closedPathZ, figures.firstZ) : figures.firstZ) else { return nil }
        let bold = traits.kind == .footway && !traits.isClosed && palette == .paper
        let width = (bold ? PathFigures.paperFootwayWidth : figures.width).value(at: z)
        // The firmer tracks are drawn heavier, and Carto narrows their band.
        let isFirmTrack = traits.kind == .track && (traits.grade == 1 || traits.grade == 2)
        let banded = isFirmTrack && z >= pathBandZ ? PathFigures.firmTrackBand : width
        return PathLook(
            color: traits.isClosed ? figures.closed : figures.open,
            width: width,
            dash: PathFigures.dash(traits, z: z),
            cap: figures.cap,
            alpha: figures.alpha,
            bandWidth: banded + 2
        )
    }

    /// What the basemap can say of one of its own paths. Carto reads `foot`,
    /// `bicycle` or `horse` before `access`, and the basemap keeps `access`
    /// alone, so a path closed to all but walkers reads as closed here. `nil`
    /// for what is no path: a pedestrian street is a road, and Carto draws no
    /// platform or corridor as one.
    static func pathTraits(detail: String?, access: String?) -> PathTraits? {
        guard let detail, !notPaths.contains(detail) else { return nil }
        return PathTraits(
            kind: PathKind(rawValue: detail) ?? .footway,
            isClosed: access.map(closingAccess.contains) ?? false
        )
    }

    /// What the extras' `paths` layer says of one of its paths. Its `access` is
    /// `no` where Carto reads the way as closed to those it is for. `nil` for a
    /// kind this build does not know.
    static func pathTraits(kind: String?, surface: String?, tracktype: String?, access: String?) -> PathTraits? {
        guard let filed = kind.flatMap(PathKind.init(rawValue:)) else { return nil }
        return PathTraits(
            kind: filed,
            surface: surface.flatMap(PathSurface.init(rawValue:)),
            grade: trackGrade(tracktype),
            isClosed: access == closedAccess
        )
    }

    private static let closedAccess = "no"

    private static let notPaths: Set<String> = ["pedestrian", "pier", "platform", "corridor"]

    static func trackGrade(_ tracktype: String?) -> Int? {
        guard let tracktype, tracktype.hasPrefix(gradePrefix) else { return nil }
        return Int(tracktype.dropFirst(gradePrefix.count)).flatMap { (1...5).contains($0) ? $0 : nil }
    }

    private static let gradePrefix = "grade"
}

nonisolated private struct PathFigures {
    let firstZ: Int
    let open: CGColor
    let closed: CGColor
    let width: ZoomCurve
    var cap: CGLineCap = .butt
    var alpha: CGFloat = 1

    static func of(_ kind: VectorTileStyle.PathKind) -> Self {
        switch kind {
        case .footway: footway
        case .cycleway: cycleway
        case .bridleway: bridleway
        case .track: track
        case .steps: steps
        }
    }

    /// `@track-grade1-width-z15`, which only the band is measured from.
    static let firmTrackBand: CGFloat = 0.75

    // swiftlint:disable no_magic_numbers
    /// Round ends take up a dash's width of the gap. Keep a pixel of
    /// daylight even on pavement, where the gaps are only three pixels.
    static let paperFootwayWidth = ZoomCurve([(14, 1.4), (15, 1.7), (16, 2)])

    // Each width is `@<kind>-width-z<zoom>` of `roads.mss`.
    private static let footway = Self(
        firstZ: 14,
        open: VectorTileStyle.color("#FA8072"),
        closed: VectorTileStyle.color("#BBBBBB"),
        width: ZoomCurve([(14, 0.7), (15, 1), (16, 1.3), (17, 1.3), (18, 1.3), (19, 1.6)]),
        cap: .round
    )
    private static let cycleway = Self(
        firstZ: 13,
        open: VectorTileStyle.color("#0000FF"),
        closed: VectorTileStyle.color("#9999FF"),
        width: ZoomCurve([(13, 0.7), (14, 0.7), (15, 0.9), (16, 0.9), (17, 0.9), (18, 1), (19, 1.3)]),
        cap: .round
    )
    private static let bridleway = Self(
        firstZ: 13,
        open: VectorTileStyle.color("#008000"),
        closed: VectorTileStyle.color("#AADDAA"),
        width: ZoomCurve([(13, 0.3), (14, 0.3), (15, 1.2)])
    )
    private static let track = Self(
        firstZ: 13,
        open: VectorTileStyle.color("#996600"),
        closed: VectorTileStyle.color("#E2C5BB"),
        width: ZoomCurve([(13, 0.5), (14, 0.5), (15, 1.5)]),
        cap: .round,
        alpha: 0.8
    )
    private static let steps = Self(
        firstZ: 14,
        open: VectorTileStyle.color("#FA8072"),
        closed: VectorTileStyle.color("#BBBBBB"),
        width: ZoomCurve([(14, 0.7), (15, 3)])
    )

    // Dashes, in pixels.
    /// A track of each grade from zoom 15, and before it.
    private static let gradedTrack: [Int: (near: [CGFloat], far: [CGFloat])] = [
        1: ([], []),
        2: ([11, 4], [8.8, 3.2]),
        3: ([7, 5], [5.6, 4]),
        4: ([4, 6], [3.2, 4.8]),
        5: ([2, 8], [1.6, 6.4]),
    ]

    static func dash(_ traits: VectorTileStyle.PathTraits, z: Int) -> [CGFloat] {
        let isNear = z >= VectorTileStyle.pathBandZ
        switch traits.kind {
        case .steps:
            return [2, 1]
        case .bridleway:
            return [4, 2]
        case .track:
            guard let graded = traits.grade.flatMap({ gradedTrack[$0] }) else { return [5, 4, 2, 4] }
            return isNear ? graded.near : graded.far
        case .footway, .cycleway:
            guard isNear else { return [1, 3] }
            switch traits.surface {
            case .paved: return z >= 17 ? [3, 3] : [z == VectorTileStyle.pathBandZ ? 2 : 3, 3.5]
            case .unpaved: return [1, 4]
            case nil: return z == VectorTileStyle.pathBandZ ? [1, 3, 2, 4] : [1, 4, 2, 3]
            }
        }
    }
    // swiftlint:enable no_magic_numbers
}
