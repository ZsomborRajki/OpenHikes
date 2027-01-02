//
//  VectorTileLabels.swift
//  OpenHikes
//
//  The names of places, lakes, bays and glaciers on a drawn tile, each in the
//  app's language where the map has one, and otherwise the local one. Every
//  other point's name is ``VectorTilePoints``'s.
//
//  A name near an edge is moved inward to fit, and one that cannot is left for
//  a deeper zoom. Which wins where two would overlap is decided alike on every
//  tile: by ``VectorTileLabelStyle/Category``, then the archive's own ranking.
//

import CoreGraphics
import CoreText
import Foundation
import OpenHikesShared

nonisolated enum VectorTileLabels {
    /// The localization the app is showing, such as `de` or `pt-PT`.
    static var appLocalization: String { Bundle.main.preferredLocalizations.first ?? "en" }

    /// The language the app is showing, whose names the map prefers.
    static var appLanguage: String { mapLanguage(of: appLocalization) }

    /// The language `localization`'s names are tagged in, without the region:
    /// the app has `pt-BR` and `pt-PT` where OpenStreetMap has one `name:pt`
    /// and Natural Earth one `pt`.
    static func mapLanguage(of localization: String) -> String {
        Locale.Language(identifier: localization).languageCode?.identifier ?? localization
    }

    /// The property keys the names are read from.
    static func propertyKeys(language: String) -> Set<String> {
        ["name", "name:\(language)", "min_zoom", "sort_key", "population_rank", "elevation"]
    }

    struct Candidate: Equatable {
        let category: VectorTileLabelStyle.Category
        let name: String
        /// Where the name belongs, in the picture's pixels.
        let anchor: CGPoint
        /// Order within a category, lower first.
        let rank: Double
        /// The size in the pixels of a 256-pixel tile, where it is not its
        /// look's own
        /// (``VectorTileLabelStyle/waterSize(zoomsPastFirst:firstZoom:)``).
        var size: CGFloat?
    }

    struct Placement: Equatable {
        /// Which of the candidates this is.
        let index: Int
        /// The name, in the picture's pixels.
        let frame: CGRect
    }

    // MARK: Choosing

    /// The names `reading` offers at its zoom whose points lie on the picture,
    /// most important first. One the archive offers before its style's first
    /// zoom waits for it: set at no size, Core Text would set it at its own.
    static func candidates(in reading: VectorTileReading, language: String) -> [Candidate] {
        let z = reading.target.z
        var found: [Candidate] = []
        // A lake's name stands in `water`; a pond's often in `pois`, and in
        // `water` too a few zooms deeper.
        for layerName in ["places", "pois", "water"] {
            for (feature, geometry) in reading.features(in: layerName, type: .point) {
                guard let category = category(of: feature, in: layerName),
                      VectorTileLabelStyle.look(of: category).size.value(at: z) > 0,
                      let name = name(of: feature, language: language),
                      Double(z) >= feature.number("min_zoom") ?? 0
                else { continue }
                for point in geometry.points(of: feature) where VectorTileReading.bounds.contains(point) {
                    found.append(Candidate(
                        category: category,
                        name: name,
                        anchor: point,
                        rank: rank(of: feature, category: category),
                        size: size(of: feature, category: category, z: z)
                    ))
                }
            }
        }
        var namedWater: Set<String> = []
        return found.sorted(by: precedes).filter { candidate in
            candidate.category != .water || namedWater.insert(candidate.name).inserted
        }
    }

    /// The name in `language`, or the local one.
    static func name(of feature: MapboxVectorTile.Feature, language: String) -> String? {
        let name = feature.string("name:\(language)") ?? feature.string("name")
        return name?.isEmpty == false ? name : nil
    }

    private static func category(
        of feature: MapboxVectorTile.Feature,
        in layerName: String
    ) -> VectorTileLabelStyle.Category? {
        let kind = feature.string("kind")
        let detail = feature.string("kind_detail")
        return switch layerName {
        case "places": .place(kind: kind, detail: detail)
        case "water": .water(kind: kind, detail: detail)
        default: .poi(kind: kind)
        }
    }

    /// Places by the archive's own `sort_key`, the larger place first;
    /// water and ice by name.
    private static func rank(of feature: MapboxVectorTile.Feature, category: VectorTileLabelStyle.Category) -> Double {
        switch category {
        case .water, .glacier: 0
        default: feature.number("sort_key") ?? -(feature.number("population_rank") ?? 0)
        }
    }

    /// A lake's, a bay's or a glacier's size by how long the archive has
    /// offered its name, and `nil` for every name set at its look's size.
    private static func size(
        of feature: MapboxVectorTile.Feature,
        category: VectorTileLabelStyle.Category,
        z: Int
    ) -> CGFloat? {
        guard category == .water || category == .glacier, let number = feature.number("min_zoom") else { return nil }
        // Any number can be in the tile, and `Int` traps on one out of its range.
        let first = Int(number.clamped(to: 0...Double(z)))
        return VectorTileLabelStyle.waterSize(zoomsPastFirst: z - first, firstZoom: first)
    }

    private static func precedes(_ lhs: Candidate, _ rhs: Candidate) -> Bool {
        if lhs.category != rhs.category { return lhs.category < rhs.category }
        if lhs.rank != rhs.rank { return lhs.rank < rhs.rank }
        if lhs.name != rhs.name { return lhs.name < rhs.name }
        if lhs.anchor.x != rhs.anchor.x { return lhs.anchor.x < rhs.anchor.x }
        return lhs.anchor.y < rhs.anchor.y
    }

    // MARK: Placing

    /// Each candidate, in order, centred on its point or moved inward from an
    /// edge, where it touches nothing that has taken `room`.
    /// - Parameter spacing: the room kept from everything placed before, and
    ///   from each edge.
    static func place(
        _ candidates: [Candidate],
        sizes: [CGSize],
        spacing: CGFloat,
        room: inout VectorTilePoints.Room
    ) -> [Placement] {
        let inner = room.bounds.insetBy(dx: spacing, dy: spacing)
        var placed: [Placement] = []
        for (index, (candidate, size)) in zip(candidates, sizes).enumerated() {
            guard size.width <= inner.width, size.height <= inner.height else { continue }
            let frame = CGRect(
                x: min(max(candidate.anchor.x - size.width / 2, inner.minX), inner.maxX - size.width),
                y: min(max(candidate.anchor.y - size.height / 2, inner.minY), inner.maxY - size.height),
                width: size.width,
                height: size.height
            )
            guard room.isFree(frame.insetBy(dx: -spacing, dy: -spacing)) else { continue }
            room.take(frame)
            placed.append(Placement(index: index, frame: frame))
        }
        return placed
    }

    // MARK: Drawing

    /// The names placed on one tile, set in their fonts and ready to draw.
    struct Layout {
        private let blocks: [InkedLines]
        let placements: [Placement]

        /// `candidates` set at `z` and placed where they find room, with
        /// `unit` pixels for each pixel of the style's 256-pixel tile.
        init(
            _ candidates: [Candidate],
            z: Int,
            unit: CGFloat,
            room: inout VectorTilePoints.Room,
            fonts: inout LabelFonts
        ) {
            blocks = candidates.map { candidate in
                let look = VectorTileLabelStyle.look(of: candidate.category)
                let size = (candidate.size ?? look.size.value(at: z)) * unit
                let font = fonts.font(size: size, face: look.face)
                return VectorTileLabels.block(
                    candidate.name,
                    font: font,
                    color: look.color,
                    unit: unit,
                    palette: fonts.palette
                )
            }
            placements = VectorTileLabels.place(
                candidates,
                sizes: blocks.map(\.size),
                spacing: VectorTileLabelStyle.spacing * unit,
                room: &room
            )
        }

        func draw(into context: CGContext) {
            context.saveGState()
            context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
            context.setLineJoin(.round)
            for placement in placements {
                blocks[placement.index].draw(in: placement.frame, context: context)
            }
            context.restoreGState()
        }
    }

    /// A place's name, broken between words at
    /// ``VectorTileLabelStyle/placeWrapEms`` of its size, as Mapnik breaks one.
    private static func block(
        _ name: String,
        font: CTFont,
        color: CGColor,
        unit: CGFloat,
        palette: VectorTilePalette
    ) -> InkedLines {
        let em = CTFontGetSize(font)
        let broken = VectorTilePoints.wrapped(name, width: em * VectorTileLabelStyle.placeWrapEms) { line in
            InkedText.width(of: line, font: font)
        }
        // Each line after the first is pulled up into the one above.
        return InkedLines(
            broken.map { InkedText($0, font: font, color: color, unit: unit, palette: palette) },
            spacing: -em * VectorTileLabelStyle.placeLineSqueeze
        )
    }
}

/// Text set in a label's font and color, with a halo, measured. Drawn into a
/// context whose y runs down and whose text matrix flips glyphs upright. Every
/// name on a tile is set here, so this is where the styles' colors become the
/// palette's.
nonisolated struct InkedText {
    let ink: CTLine
    /// None where the halo has no width: a stroke of no width is CoreText's
    /// default, filling the letters in black.
    let halo: CTLine?
    let width: CGFloat
    let ascent: CGFloat
    let descent: CGFloat

    /// - Parameter haloWidth: how far the halo reaches past the letters, in the
    ///   pixels of the style's 256-pixel tile.
    init(
        _ text: String,
        font: CTFont,
        color: CGColor,
        unit: CGFloat,
        palette: VectorTilePalette,
        halo haloColor: CGColor = VectorTileLabelStyle.halo,
        haloWidth: CGFloat = VectorTileLabelStyle.haloWidth
    ) {
        let size = CTFontGetSize(font)
        let key = { (name: CFString) in NSAttributedString.Key(name as String) }
        ink = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
            key(kCTFontAttributeName): font,
            key(kCTForegroundColorAttributeName): palette.color(color, as: .text),
        ]))
        // A positive stroke width strokes without filling. It is a share of
        // the font's size, and half of it lies outside the letters.
        let haloPercent = 2 * haloWidth * unit / max(size, 1) * 100
        halo = haloPercent > 0 ? CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
            key(kCTFontAttributeName): font,
            key(kCTStrokeColorAttributeName): palette.color(haloColor, as: .halo),
            key(kCTStrokeWidthAttributeName): haloPercent,
        ])) : nil
        var rise: CGFloat = 0
        var fall: CGFloat = 0
        width = CGFloat(CTLineGetTypographicBounds(ink, &rise, &fall, nil))
        ascent = rise
        descent = fall
    }

    func drawHalo(at baseline: CGPoint, context: CGContext) {
        guard let halo else { return }
        context.textPosition = baseline
        CTLineDraw(halo, context)
    }

    func drawInk(at baseline: CGPoint, context: CGContext) {
        context.textPosition = baseline
        CTLineDraw(ink, context)
    }

    /// How wide `text` is in `font`, without setting it to draw.
    static func width(of text: String, font: CTFont) -> CGFloat {
        let key = NSAttributedString.Key(kCTFontAttributeName as String)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [key: font]))
        return CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
    }
}

/// The fonts one tile's names are set in, each made once: making the system
/// font is most of what setting a name costs. It carries the tile's palette
/// too, because every layout that sets a name is handed it.
nonisolated struct LabelFonts {
    let language: String
    let palette: VectorTilePalette
    private var made: [Key: CTFont] = [:]

    init(language: String, palette: VectorTilePalette) {
        self.language = language
        self.palette = palette
    }

    mutating func font(size: CGFloat, face: VectorTileLabelStyle.Face) -> CTFont {
        let key = Key(size: size, face: face)
        if let font = made[key] { return font }
        let font = VectorTileLabelStyle.font(size: size, face: face, language: language)
        made[key] = font
        return font
    }

    private struct Key: Hashable {
        let size: CGFloat
        let face: VectorTileLabelStyle.Face
    }
}
