//
//  VectorTilePointStyle.swift
//  OpenHikes
//
//  How each kind of point in the archive's `pois` layer is drawn: its icon and
//  color, the zoom it appears from, and its name. The figures are OpenStreetMap
//  Carto's, read out of its rules by `Scripts/carto-points.sh` into
//  `VectorTilePoints.json`, with the icons they name in `CartoIcons.xcassets`;
//  both are CC0. Re-run the script to move to another Carto release.
//  ``trailIcons`` shows a few icons earlier without changing the table.
//
//  The table is keyed by a tag's value alone (`parking`), as the archive names
//  a point, with variants by `kind_detail` and by whether the point has a name.
//  A kind carries a second set of bands where Carto draws it differently under
//  restricted access, and one for each range of area sizes its rules tell
//  apart. A point without a size is drawn as a point is.
//

import CoreGraphics
import Foundation

nonisolated struct VectorTilePointStyle: Sendable {
    /// The Carto release the table was read from.
    let source: String
    /// The `access` values Carto draws a point as restricted for.
    private let restrictedAccess: Set<String>
    /// The largest area Carto draws at a point, in the square pixels of a
    /// 256-pixel tile at the zoom drawn. A larger protected area is named along
    /// its edge (`VectorTileLineLabels+Areas.swift`).
    let areaLimit: Double
    private let entries: [String: [Entry]]

    /// How a point of one kind is drawn at one zoom.
    struct Look: Sendable {
        /// Drawn after everything else, and only where room is left: benches,
        /// bins, gates and wayside crosses.
        let lowPriority: Bool
        /// Where one of Carto's stations stands in the order of their own layer
        /// (`stations.mss`), or `nil` for every other point.
        let stationOrder: Int?
        /// Whether the name carries the point's height under it.
        let showsElevation: Bool
        let icons: [Icon]
        let text: Text?

        /// Order within the last layer: gates and stiles first, then the trail
        /// icons in the order they came into view, so a bin cannot replace its
        /// bench up close.
        var trailIconZoom: Int?
        /// Shown before Carto's first zoom for it, and placed last, so it takes
        /// no name's room.
        var isEarlyIcon = false

        var isStation: Bool { stationOrder != nil }
    }

    struct Icon: Sendable {
        /// The icon in `CartoIcons.xcassets`, or none for a plain dot.
        let asset: String?
        /// None for an icon drawn in its own colors.
        let fill: CGColor?
        /// In the pixels of a 256-pixel tile, as every size in the style is.
        let size: CGSize
        let opacity: CGFloat
        /// A dot's outline: none where it has none.
        let outline: (color: CGColor, width: CGFloat)?
        /// Drawn even where something else stands.
        let allowsOverlap: Bool
        /// Leaves its room to whatever is placed after it.
        let ignoresPlacement: Bool
    }

    struct Text: Sendable {
        let size: CGFloat
        let color: CGColor
        let halo: CGColor
        let haloRadius: CGFloat
        /// From the point down to the top of the name; above it where negative.
        let offset: CGFloat
        /// The width a name breaks onto a new line at, between words.
        let wrapWidth: CGFloat
        /// Added to each line's height: Carto draws a name's lines close.
        let lineSpacing: CGFloat
        let face: VectorTileLabelStyle.Face
        let opacity: CGFloat
    }

    /// When a trail icon is shown early. Where an explicit grant is needed an
    /// absent tag says nothing, because the basemap drops even
    /// `access=customers` from toilets.
    struct TrailIcon: Sendable {
        let zoom: Int
        /// Empty when Carto's usual access check is enough.
        var allowedAccess: Set<String> = []

        func admits(_ access: String?) -> Bool {
            allowedAccess.isEmpty || access.map(allowedAccess.contains) == true
        }
    }

    /// Icons shown earlier than Carto shows them, so places to rest and signs
    /// come up while the next junction is still in view: at zoom 17 a tile
    /// covers about 200 meters, and at Carto's zoom 50. Bins and boards often
    /// stand beside them and wait one zoom more.
    ///
    /// Keyed by the table's kind and, for information points, its detail.
    /// ``VectorTileDrawing`` reads it too.
    static let trailIcons = [
        "bench": TrailIcon(zoom: VectorTileStyle.z17),
        "toilets": TrailIcon(zoom: VectorTileStyle.z17, allowedAccess: ["yes", "permissive", "public"]),
        "information=guidepost": TrailIcon(zoom: VectorTileStyle.z17),
        "information=map": TrailIcon(zoom: VectorTileStyle.z17),
        "information=tactile_map": TrailIcon(zoom: VectorTileStyle.z17),
        "information=board": TrailIcon(zoom: VectorTileStyle.z18),
        "waste_basket": TrailIcon(zoom: VectorTileStyle.z18),
    ]

    /// How a point of `kind` is drawn at zoom `z`, or `nil` where it is hidden.
    /// - Parameters:
    ///   - detail: the archive's `kind_detail`: a religion, a sport, a car
    ///     park's `parking`.
    ///   - pixels: the size of the area the point stands for, at zoom `z`.
    func look(
        kind: String,
        detail: String?,
        named: Bool,
        z: Int,
        access: String? = nil,
        pixels: Double? = nil
    ) -> Look? {
        guard let variants = entries[kind] else { return nil }
        let fitting = variants.filter { $0.naming.admits(named: named) }
        let entry = fitting.first { $0.detail != nil && $0.detail == detail } ?? fitting.first { $0.detail == nil }
        guard let entry else { return nil }
        let restricted = access.map(restrictedAccess.contains) == true
        var bands = restricted ? entry.restricted : entry.bands
        if let pixels {
            guard pixels < areaLimit else { return nil }
            let areas = restricted ? entry.restrictedAreas : entry.areas
            if let range = areas.last(where: { $0.above < pixels }) { bands = range.bands }
        }
        guard let band = bands.first(where: { $0.zooms.contains(z) }) else {
            // Before Carto's first band, borrow only its icon, and keep every
            // restriction and every later gap.
            guard !restricted, let trail = entry.trailIcon, z >= trail.zoom, trail.admits(access),
                  let first = bands.first, z < first.zooms.lowerBound, !first.icons.isEmpty
            else { return nil }
            return Look(
                lowPriority: true,
                stationOrder: nil,
                showsElevation: false,
                icons: first.icons,
                text: nil,
                trailIconZoom: trail.zoom,
                isEarlyIcon: true
            )
        }
        return Look(
            lowPriority: entry.lowPriority,
            stationOrder: entry.stationOrder,
            showsElevation: entry.showsElevation,
            icons: band.icons,
            text: band.text,
            trailIconZoom: entry.lowPriority ? entry.trailIcon?.zoom : nil
        )
    }

    private init(source: String, restrictedAccess: Set<String>, areaLimit: Double, entries: [String: [Entry]]) {
        self.source = source
        self.restrictedAccess = restrictedAccess
        self.areaLimit = areaLimit
        self.entries = entries
    }

    /// Every icon the table names, which `CartoIcons.xcassets` must hold.
    var assets: Set<String> {
        let bands = entries.values.joined().flatMap { entry in
            entry.bands + entry.restricted + (entry.areas + entry.restrictedAreas).flatMap(\.bands)
        }
        return Set(bands.flatMap(\.icons).compactMap(\.asset))
    }

    var kindCount: Int { entries.count }

    private struct Entry: Sendable {
        let detail: String?
        let trailIcon: TrailIcon?
        let naming: Naming
        let lowPriority: Bool
        let stationOrder: Int?
        let showsElevation: Bool
        let bands: [Band]
        /// Where access is restricted: the same as `bands` for most kinds, and
        /// nothing where empty.
        let restricted: [Band]
        /// How an area is drawn, by its size, smallest range first. Empty for a
        /// kind drawn the same at any size; an area below the first range is
        /// drawn as a point is.
        let areas: [AreaBands]
        /// The same where its access is restricted.
        let restrictedAreas: [AreaBands]
    }

    /// The bands for an area larger than `above` pixels, until the next
    /// range's.
    private struct AreaBands: Sendable {
        let above: Double
        let bands: [Band]
    }

    private struct Band: Sendable {
        let zooms: ClosedRange<Int>
        let icons: [Icon]
        let text: Text?
    }

    /// Which points a variant is for.
    private enum Naming: Sendable {
        case either
        case named
        case unnamed

        func admits(named: Bool) -> Bool {
            switch self {
            case .either: true
            case .named: named
            case .unnamed: !named
            }
        }
    }
}

// MARK: - Named squares

nonisolated extension VectorTilePointStyle {
    /// The name of a street or a square mapped as an area, as Carto's
    /// `roads-area-text-name` writes it (`roads.mss`): from zoom 17, or from
    /// zoom 15 where it covers 3,000 square pixels. The basemap gives no area,
    /// only the zoom it first offers the name at, graded by area: one before
    /// zoom 15 is taken for large enough.
    /// - Parameter firstZoom: the archive's `min_zoom` for the point.
    static func square(z: Int, firstZoom: Double?) -> Look? {
        let isLarge = (firstZoom ?? .infinity) < Double(squareNameZ)
        guard z >= VectorTileStyle.z17 || (isLarge && z >= squareNameZ) else { return nil }
        return Look(
            lowPriority: false,
            stationOrder: nil,
            showsElevation: false,
            icons: [],
            text: Text(
                size: squareNameSize,
                color: VectorTileStyle.color("#000000"),
                halo: VectorTileLabelStyle.halo,
                haloRadius: 1,
                offset: 0,
                wrapWidth: 30,
                lineSpacing: squareLineSpacing,
                face: .regular,
                opacity: 1
            )
        )
    }

    private static let squareNameZ = 15
    private static let squareNameSize: CGFloat = 11
    private static let squareLineSpacing: CGFloat = -1.7
}

// MARK: - Reading the table

nonisolated extension VectorTilePointStyle {
    /// The table the app ships, or an empty one where it cannot be read:
    /// the map is then drawn without its points.
    static let bundled: Self = {
        guard let url = Bundle.main.url(forResource: "VectorTilePoints", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let style = try? Self(json: data)
        else { return Self(source: "", restrictedAccess: [], areaLimit: 0, entries: [:]) }
        return style
    }()

    /// The table `Scripts/carto-points.sh` writes.
    init(json: Data) throws {
        let file = try JSONDecoder().decode(File.self, from: json)
        source = file.source
        restrictedAccess = Set(file.restrictedAccess)
        areaLimit = file.areaLimit
        entries = Dictionary(grouping: file.entries, by: \.kind).mapValues { entries in
            entries.map { entry in
                Entry(
                    detail: entry.detail,
                    trailIcon: Self.trailIcons[entry.detail.map { "\(entry.kind)=\($0)" } ?? entry.kind],
                    naming: entry.naming,
                    lowPriority: entry.lowPriority,
                    stationOrder: entry.stationOrder,
                    showsElevation: entry.showsElevation,
                    bands: entry.bands.map(\.band),
                    restricted: entry.restricted.map(\.band),
                    areas: entry.areas.map(\.areaBands),
                    restrictedAreas: entry.restrictedAreas.map(\.areaBands)
                )
            }
        }
    }

    private struct File: Decodable {
        let source: String
        let restrictedAccess: [String]
        let areaLimit: Double
        let entries: [FileEntry]
    }

    /// An entry as written. A kind without `restricted` is drawn the same
    /// whatever its access, and one without `areas` whatever its size.
    private struct FileEntry: Decodable {
        let kind: String
        let detail: String?
        let naming: Naming
        let lowPriority: Bool
        let stationOrder: Int?
        let showsElevation: Bool
        let bands: [FileBand]
        let restricted: [FileBand]
        let areas: [FileAreaBands]
        let restrictedAreas: [FileAreaBands]

        private enum CodingKeys: String, CodingKey {
            case kind = "kind"
            case detail = "detail"
            case named = "named"
            case lowPriority = "lowPriority"
            case station = "station"
            case elevation = "elevation"
            case bands = "bands"
            case restricted = "restricted"
            case areas = "areas"
            case restrictedAreas = "restrictedAreas"
        }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            kind = try container.decode(String.self, forKey: .kind)
            detail = try container.decodeIfPresent(String.self, forKey: .detail)
            naming = try container.decodeIfPresent(Bool.self, forKey: .named)
                .map { $0 ? Naming.named : .unnamed } ?? .either
            lowPriority = try container.decode(Bool.self, forKey: .lowPriority)
            stationOrder = try container.decodeIfPresent(Int.self, forKey: .station)
            showsElevation = try container.decodeIfPresent(Bool.self, forKey: .elevation) ?? false
            bands = try container.decode([FileBand].self, forKey: .bands)
            restricted = try container.decodeIfPresent([FileBand].self, forKey: .restricted) ?? bands
            areas = try container.decodeIfPresent([FileAreaBands].self, forKey: .areas) ?? []
            restrictedAreas = try container.decodeIfPresent([FileAreaBands].self, forKey: .restrictedAreas) ?? areas
        }
    }

    private struct FileAreaBands: Decodable {
        let above: Double
        let bands: [FileBand]

        var areaBands: AreaBands {
            AreaBands(above: above, bands: bands.map(\.band))
        }
    }

    private struct FileBand: Decodable {
        let from: Int
        let to: Int
        let icons: [FileIcon]
        let text: FileText?

        var band: Band {
            Band(zooms: from...max(from, to), icons: icons.map(\.icon), text: text?.text)
        }
    }

    /// An icon as written, where Mapnik's defaults are left out.
    private struct FileIcon: Decodable {
        let asset: String?
        let fill: String?
        let width: Double
        let height: Double
        let opacity: Double?
        let lineWidth: Double?
        let lineColor: String?
        let allowOverlap: Bool
        let ignorePlacement: Bool

        private enum CodingKeys: String, CodingKey {
            case asset = "asset"
            case fill = "fill"
            case width = "width"
            case height = "height"
            case opacity = "opacity"
            case lineWidth = "lineWidth"
            case lineColor = "lineColor"
            case allowOverlap = "allowOverlap"
            case ignorePlacement = "ignorePlacement"
        }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            asset = try container.decodeIfPresent(String.self, forKey: .asset)
            fill = try container.decodeIfPresent(String.self, forKey: .fill)
            width = try container.decode(Double.self, forKey: .width)
            height = try container.decode(Double.self, forKey: .height)
            opacity = try container.decodeIfPresent(Double.self, forKey: .opacity)
            lineWidth = try container.decodeIfPresent(Double.self, forKey: .lineWidth)
            lineColor = try container.decodeIfPresent(String.self, forKey: .lineColor)
            allowOverlap = try container.decodeIfPresent(Bool.self, forKey: .allowOverlap) ?? false
            ignorePlacement = try container.decodeIfPresent(Bool.self, forKey: .ignorePlacement) ?? false
        }

        var icon: Icon {
            let outline = lineWidth.flatMap { width in
                width > 0 ? (VectorTileStyle.color(lineColor ?? "#000000"), CGFloat(width)) : nil
            }
            return Icon(
                asset: asset,
                fill: fill.map { VectorTileStyle.color($0) },
                size: CGSize(width: width, height: height),
                opacity: CGFloat(opacity ?? 1),
                outline: outline,
                allowsOverlap: allowOverlap,
                ignoresPlacement: ignorePlacement
            )
        }
    }

    private struct FileText: Decodable {
        let field: String
        let size: Double
        let fill: String
        let halo: String
        let haloRadius: Double
        let dy: Double
        let wrapWidth: Double
        let lineSpacing: Double
        let face: String
        let opacity: Double?

        /// The name, or nothing: the archive keeps no `ref` or `operator`.
        var text: Text? {
            guard field == "name" else { return nil }
            let typeface: VectorTileLabelStyle.Face = switch face {
            case "italic": .italic
            case "bold": .bold
            default: .regular
            }
            return Text(
                size: CGFloat(size),
                color: VectorTileStyle.color(fill),
                halo: VectorTileStyle.color(halo),
                haloRadius: CGFloat(haloRadius),
                offset: CGFloat(dy),
                wrapWidth: CGFloat(wrapWidth),
                lineSpacing: CGFloat(lineSpacing),
                face: typeface,
                opacity: CGFloat(opacity ?? 1)
            )
        }
    }
}
