//
//  VectorTilePoints.swift
//  OpenHikes
//
//  The points on a drawn tile: car parks, summits, huts, shops, stops, benches
//  and gates, each with OpenStreetMap Carto's icon and, where Carto writes one,
//  its name (``VectorTilePointStyle``). An icon and its name are placed apart,
//  as Carto's two layers place them, so a name can stand where its icon found
//  no room; a station's are placed together.
//
//  An area is a point inside it. The vector extras give one with the area's
//  size, which Carto draws it by, and give the points the basemap files unlike
//  Carto; the basemap's copy is then left out (``Superseded``).
//

import CoreGraphics
import CoreText
import Foundation
import RealModule

/// What a tile's points are drawn from: Carto's table and its icons.
nonisolated struct VectorTilePointSet: Sendable {
    let style: VectorTilePointStyle
    let icons: any VectorTileIconDrawing

    static let standard = Self(style: .bundled, icons: CatalogIcons.shared)
}

nonisolated enum VectorTilePoints {
    struct Candidate {
        /// Where the point is, in the picture's pixels.
        let anchor: CGPoint
        /// The label's lines as written: the name, and a height under it where
        /// Carto writes one. Empty for neither.
        let lines: [String]
        let look: VectorTilePointStyle.Look
        let rank: Rank
    }

    /// Carto's order within one turn, settled the same way on every tile.
    struct Rank: Comparable {
        /// A station before a halt or a tram stop, and those before a subway
        /// entrance; the trail icons' order in the last layer; 0 for every
        /// other point.
        let order: Int
        let height: Double
        /// The area's size on the picture, Carto's `way_pixels`; 0 for a point.
        var pixels: Double = 0
        let minimumZoom: Double
        let name: String
        let x: CGFloat
        let y: CGFloat

        /// Whether the point is one Carto orders by height, and has one.
        var isByHeight: Bool { height > -.infinity }

        static func < (lhs: Self, rhs: Self) -> Bool {
            let (left, right) = ((lhs.order, -lhs.height, -lhs.pixels), (rhs.order, -rhs.height, -rhs.pixels))
            guard left == right else { return left < right }
            return (lhs.minimumZoom, lhs.name, lhs.x, lhs.y) < (rhs.minimumZoom, rhs.name, rhs.x, rhs.y)
        }
    }

    /// The kinds Carto orders by height.
    private static let rankedByHeight: Set<String> = ["peak", "volcano", "saddle", "mountain_pass"]

    /// Kinds the extras file as Carto does where the basemap may not: huts it
    /// files by their `amenity`, stops it keeps without their `station` tag,
    /// historic kinds it files as attractions, and trail amenities whose
    /// `access` it drops, or an unmarked copy would show beside a restricted
    /// one.
    static let supersedingKinds: Set<String> = [
        "alpine_hut", "wilderness_hut", "station", "halt", "tram_stop",
        "castle", "fort", "manor", "monument", "memorial", "archaeological_site", "city_gate", "wayside_cross",
        "wayside_shrine",
        "bench", "toilets", "waste_basket",
    ]

    /// The basemap's kind for a named street or square mapped as an area,
    /// whose name Carto writes inside it (``VectorTilePointStyle/square(z:firstZoom:)``).
    static let squareKind = "pedestrian"

    /// The layer the points are in, in the basemap and the extras alike.
    private static let layerName = "pois"

    // MARK: Choosing

    /// The points `reading` offers at its zoom whose positions lie on the
    /// picture, in the order they claim room. One beyond is the neighbouring
    /// tile's.
    /// - Parameter height: a height in meters as the reader reads one.
    static func candidates(
        in reading: VectorTileReading,
        language: String,
        height: (Double) -> String,
        style: VectorTilePointStyle
    ) -> [Candidate] {
        let z = reading.target.z
        let superseded = Superseded(in: reading)
        var found: [Candidate] = []
        for (feature, geometry) in reading.features(in: layerName, type: .point) {
            guard let kind = feature.string("kind"), !superseded.repeats(feature) else { continue }
            let name = VectorTileLabels.name(of: feature, language: language)
            let detail = feature.string("kind_detail")
            let pixels = feature.number(sizeKey).map { $0 * pow(4, Double(z)) }
            let square = kind == squareKind && name != nil
                ? VectorTilePointStyle.square(z: z, firstZoom: feature.number("min_zoom"))
                : nil
            guard let look = square ?? style.look(
                kind: kind,
                detail: detail,
                named: name != nil,
                z: z,
                access: feature.string("access"),
                pixels: pixels
            ) else { continue }
            let elevation = feature.number("elevation")
            var lines: [String] = []
            if look.text != nil {
                if let name { lines.append(name) }
                if look.showsElevation, let elevation { lines.append(height(elevation)) }
            }
            guard !look.icons.isEmpty || !lines.isEmpty else { continue }
            for point in geometry.points(of: feature) where VectorTileReading.bounds.contains(point) {
                found.append(Candidate(anchor: point, lines: lines, look: look, rank: Rank(
                    order: look.stationOrder ?? look.trailIconZoom ?? 0,
                    height: rankedByHeight.contains(kind) ? elevation ?? -.infinity : -.infinity,
                    pixels: pixels ?? 0,
                    minimumZoom: feature.number("min_zoom") ?? .infinity,
                    name: name ?? "",
                    x: point.x,
                    y: point.y
                )))
            }
        }
        return found.sorted { $0.rank < $1.rank }
    }

    /// The property the vector extras give an area's size in: the square
    /// pixels it covers of the whole world drawn as one 256-pixel tile, so
    /// 4 to the power of a zoom times it at that zoom.
    static let sizeKey = "area"

    /// The extras' points that stand in the basemap's place: an area given with
    /// its size, and a point of one of the ``supersedingKinds``. The basemap's
    /// point goes by the same element id, or by the same name at the same spot,
    /// for a point either archive gives without its id.
    private struct Superseded {
        private let elements: Set<UInt64>
        private let spots: [String: [CGPoint]]
        private let geometry: VectorTileGeometry
        /// How far apart two points of one thing may stand: two steps of the
        /// archive's grid. Both archives put it on the same step.
        private let reach: CGFloat

        init(in reading: VectorTileReading) {
            geometry = reading.geometry(of: layerName)
            var ids: Set<UInt64> = []
            var found: [String: [CGPoint]] = [:]
            for (feature, _) in reading.features(in: layerName, type: .point) where Self.supersedes(feature) {
                if feature.isFromExtras, let id = feature.id.flatMap(VectorTileAreaDetails.basemapID(ofExtras:)) {
                    ids.insert(id)
                }
                guard let name = feature.string("name") else { continue }
                found[name, default: []] += geometry.points(of: feature)
            }
            elements = ids
            spots = found
            reach = 2 * geometry.scale
        }

        /// Whether `feature` is the basemap's point for a thing the extras
        /// give.
        func repeats(_ feature: MapboxVectorTile.Feature) -> Bool {
            guard !Self.supersedes(feature) else { return false }
            if !feature.isFromExtras, let id = feature.id, elements.contains(id) { return true }
            guard let name = feature.string("name"), let named = spots[name] else { return false }
            return geometry.points(of: feature).contains { point in
                named.contains { sameSpot($0, point) }
            }
        }

        /// Whether two points stand within ``reach`` on each axis. Never for
        /// one that is not finite: `isApproximatelyEqual` calls two equal
        /// infinities equal.
        private func sameSpot(_ lhs: CGPoint, _ rhs: CGPoint) -> Bool {
            guard lhs.x.isFinite, lhs.y.isFinite, rhs.x.isFinite, rhs.y.isFinite else { return false }
            return lhs.x.isApproximatelyEqual(to: rhs.x, absoluteTolerance: reach)
                && lhs.y.isApproximatelyEqual(to: rhs.y, absoluteTolerance: reach)
        }

        private static func supersedes(_ feature: MapboxVectorTile.Feature) -> Bool {
            if feature.number(sizeKey) != nil { return true }
            guard feature.isFromExtras, let kind = feature.string("kind") else { return false }
            return supersedingKinds.contains(kind)
        }
    }

    // MARK: Placing

    /// The room taken on one tile, by names and icons alike.
    struct Room {
        let bounds: CGRect
        private(set) var taken: [CGRect]

        init(bounds: CGRect, taken: [CGRect]) {
            self.bounds = bounds
            self.taken = taken
        }

        /// `frame` moved inside the tile, by no more than it crossed the edge,
        /// or `nil` where it is larger than the tile. A label belongs to the
        /// tile its point lies in and never crosses its edge: the tile beside
        /// is drawn apart, and could not finish it.
        func inside(_ frame: CGRect) -> CGRect? {
            guard frame.width <= bounds.width, frame.height <= bounds.height else { return nil }
            return frame.offsetBy(
                dx: max(bounds.minX - frame.minX, 0) + min(bounds.maxX - frame.maxX, 0),
                dy: max(bounds.minY - frame.minY, 0) + min(bounds.maxY - frame.maxY, 0)
            )
        }

        func isFree(_ frame: CGRect) -> Bool {
            !taken.contains { $0.intersects(frame) }
        }

        mutating func take(_ frame: CGRect) {
            taken.append(frame)
        }
    }

    /// The icons placed on one tile.
    struct Icons {
        private var placed: [(icon: VectorTilePointStyle.Icon, frame: CGRect)] = []

        /// How many points got their icons.
        private(set) var count = 0

        /// Where each icon stands, in the picture's pixels.
        var frames: [CGRect] { placed.map(\.frame) }

        /// Each candidate's icons centred on its point, where they find room.
        /// - Parameter unit: pixels for each pixel of the style's 256-pixel tile.
        init(_ candidates: [Candidate], unit: CGFloat, room: inout Room) {
            for candidate in candidates {
                place(candidate, unit: unit, room: &room)
            }
        }

        /// Where the candidate's icons stand centred on its point, before the
        /// tile's edge moves them in, and the room they take together; `nil`
        /// for none.
        static func frames(of candidate: Candidate, unit: CGFloat) -> (icons: [CGRect], whole: CGRect)? {
            let standing = candidate.look.icons.map { icon in
                CGRect(
                    x: candidate.anchor.x - icon.size.width * unit / 2,
                    y: candidate.anchor.y - icon.size.height * unit / 2,
                    width: icon.size.width * unit,
                    height: icon.size.height * unit
                )
            }
            guard let first = standing.first else { return nil }
            return (standing, standing.dropFirst().reduce(first) { $0.union($1) })
        }

        /// The candidate's icons centred on its point, where they find room.
        mutating func place(_ candidate: Candidate, unit: CGFloat, room: inout Room) {
            guard let (iconFrames, whole) = Self.frames(of: candidate, unit: unit),
                  let moved = room.inside(whole)
            else { return }
            let shift = CGPoint(x: moved.minX - whole.minX, y: moved.minY - whole.minY)
            let lead = candidate.look.icons[0]
            guard lead.allowsOverlap || room.isFree(moved) else { return }
            if !lead.ignoresPlacement { room.take(moved) }
            for (icon, frame) in zip(candidate.look.icons, iconFrames) {
                placed.append((icon, frame.offsetBy(dx: shift.x, dy: shift.y)))
            }
            count += 1
        }

        /// Each icon in `palette`'s color for it.
        func draw(
            into context: CGContext,
            icons: any VectorTileIconDrawing,
            palette: VectorTilePalette = .carto
        ) {
            for (icon, frame) in placed {
                let fill = icon.fill.map { palette.color($0, as: .icon) }
                context.saveGState()
                context.setAlpha(icon.opacity)
                if let asset = icon.asset {
                    if let image = icons.image(asset: asset, fill: fill, size: frame.size) {
                        // The picture's rows run up; the tile's down.
                        context.translateBy(x: frame.minX, y: frame.maxY)
                        context.scaleBy(x: 1, y: -1)
                        context.draw(image, in: CGRect(origin: .zero, size: frame.size))
                    }
                } else {
                    context.setFillColor(fill ?? palette.color(VectorTileStyle.color("#0000FF"), as: .icon))
                    context.fillEllipse(in: frame)
                    if let outline = icon.outline {
                        context.setStrokeColor(palette.color(outline.color, as: .line))
                        context.setLineWidth(outline.width * frame.width / max(icon.size.width, 1))
                        context.strokeEllipse(in: frame)
                    }
                }
                context.restoreGState()
            }
        }
    }

    /// The points' names placed on one tile.
    struct Names {
        private var placed: [(block: NameBlock, frame: CGRect)] = []

        var count: Int { placed.count }

        /// Where each name stands, in the picture's pixels.
        var frames: [CGRect] { placed.map(\.frame) }

        /// Each candidate's name as its style offsets it, where it finds room.
        /// - Parameter margin: the room each name keeps from everything placed
        ///   before it and from the tile's edge, in the picture's pixels.
        init(
            _ candidates: [Candidate],
            unit: CGFloat,
            room: inout Room,
            fonts: inout LabelFonts,
            margin: CGFloat = 0
        ) {
            for candidate in candidates {
                place(candidate, unit: unit, room: &room, fonts: &fonts, margin: margin)
            }
        }

        /// The candidate's name under, over or on its point, where it finds
        /// room `margin` pixels clear of everything placed before it. The halo
        /// and `margin` stay inside the tile: the tile beside cannot finish a
        /// halo, and its names cannot see this one.
        ///
        /// A name the edge would move back over its own point goes on the
        /// point's other side where it fits: a summit near the foot of its tile
        /// would otherwise stay unnamed until a zoom whose tiles are cut
        /// elsewhere.
        mutating func place(
            _ candidate: Candidate,
            unit: CGFloat,
            room: inout Room,
            fonts: inout LabelFonts,
            margin: CGFloat = 0
        ) {
            guard !candidate.lines.isEmpty, let style = candidate.look.text else { return }
            let block = NameBlock(candidate.lines, style: style, unit: unit, fonts: &fonts)
            let reach = style.haloRadius * unit + margin
            let offset = style.offset * unit
            let size = block.size
            guard let styled = Self.fitted(size, at: candidate.anchor, offset: offset, reach: reach, in: room) else {
                return
            }
            var frame = styled.frame
            if styled.isPushedBack {
                let icons = Icons.frames(of: candidate, unit: unit)?.whole
                let lift = icons.flatMap { whole in room.inside(whole).map { $0.minY - whole.minY } } ?? 0
                let icon = CGPoint(x: candidate.anchor.x, y: candidate.anchor.y + lift)
                if let other = Self.fitted(size, at: icon, offset: -offset, reach: reach, in: room),
                   !other.isPushedBack, room.isFree(other.frame.insetBy(dx: -margin, dy: -margin)) {
                    frame = other.frame
                }
            }
            guard room.isFree(frame.insetBy(dx: -margin, dy: -margin)) else { return }
            room.take(frame)
            placed.append((block, frame))
        }

        /// Where a name of `size` stands by the point at `anchor`, moved inside
        /// the tile with `reach` to spare, or `nil` for one larger than the
        /// tile: `offset` below the point, above it where negative, centred on
        /// it at 0. And whether the edge pushed it back towards its point.
        private static func fitted(
            _ size: CGSize,
            at anchor: CGPoint,
            offset: CGFloat,
            reach: CGFloat,
            in room: Room
        ) -> (frame: CGRect, isPushedBack: Bool)? {
            let top = offset > 0 ? anchor.y + offset
                : offset < 0 ? anchor.y + offset - size.height
                : anchor.y - size.height / 2
            let frame = CGRect(x: anchor.x - size.width / 2, y: top, width: size.width, height: size.height)
            guard let inside = room.inside(frame.insetBy(dx: -reach, dy: -reach)) else { return nil }
            let moved = inside.insetBy(dx: reach, dy: reach)
            return (moved, offset > 0 ? moved.minY < frame.minY : offset < 0 && moved.maxY > frame.maxY)
        }

        func draw(into context: CGContext) {
            context.saveGState()
            context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
            context.setLineJoin(.round)
            for (block, frame) in placed {
                block.draw(in: frame, context: context)
            }
            context.restoreGState()
        }
    }

    /// Carto's stations placed on one tile: each station's icon, then its name,
    /// before the next station's, because one layer draws both.
    struct Stations {
        private(set) var icons: Icons
        private(set) var names: Names

        init(_ candidates: [Candidate], unit: CGFloat, room: inout Room, fonts: inout LabelFonts) {
            icons = Icons([], unit: unit, room: &room)
            names = Names([], unit: unit, room: &room, fonts: &fonts)
            for candidate in candidates {
                icons.place(candidate, unit: unit, room: &room)
                names.place(candidate, unit: unit, room: &room, fonts: &fonts)
            }
        }
    }

    /// `text` broken between words as Mapnik breaks a name: a line ends after
    /// the word that made it wider than `width`.
    static func wrapped(_ text: String, width: CGFloat, measure: (String) -> CGFloat) -> [String] {
        let words = text.split(separator: " ").map(String.init)
        guard width > 0, words.count > 1 else { return [text] }
        var lines: [String] = []
        var line = ""
        for word in words {
            line = line.isEmpty ? word : line + " " + word
            if measure(line) > width {
                lines.append(line)
                line = ""
            }
        }
        if !line.isEmpty { lines.append(line) }
        return lines
    }
}

/// A point's name, broken into lines and set in its style.
nonisolated private struct NameBlock {
    let lines: InkedLines
    let opacity: CGFloat

    var size: CGSize { lines.size }

    init(_ text: [String], style: VectorTilePointStyle.Text, unit: CGFloat, fonts: inout LabelFonts) {
        let font = fonts.font(size: style.size * unit, face: style.face)
        let palette = fonts.palette
        let set = { (line: String) in
            InkedText(
                line,
                font: font,
                color: style.color,
                unit: unit,
                halo: style.halo,
                haloWidth: style.haloRadius,
                palette: palette
            )
        }
        let width = style.wrapWidth * unit
        let measure = { (line: String) in InkedText.width(of: line, font: font) }
        lines = InkedLines(
            text.flatMap { VectorTilePoints.wrapped($0, width: width, measure: measure) }.map(set),
            spacing: style.lineSpacing * unit
        )
        opacity = style.opacity
    }

    func draw(in frame: CGRect, context: CGContext) {
        context.saveGState()
        context.setAlpha(opacity)
        lines.draw(in: frame, context: context)
        context.restoreGState()
    }
}
