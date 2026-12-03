//
//  VectorTilePainter+Relief.swift
//  OpenHikes
//
//  The relief of a drawn tile, on a map that shades it: the light and shadow
//  of its ground (``ReliefShading``) and the lines along which the ground is
//  at one height (``ReliefContours``), over the ground and what grows on it
//  and under the water, the roads and the names. A lake is level, and its
//  heights are the noisiest Copernicus has, so the water is drawn over both.
//  The heights written along the lines are names, and wait for the names'
//  turn (``VectorTileContourFigures``).
//

import CoreGraphics

/// What a tile's relief is drawn from: the heights of its ground, and how
/// the map lights them.
nonisolated struct VectorTileRelief: Sendable {
    /// How a map draws its relief. A provider names one
    /// (``TileProvider/relief``), and a map with none draws no relief.
    enum Style: Sendable, Hashable {
        /// A dark map's: OpenHikes Terrain Dark's, lit for a dark page.
        case dark
        /// A light map's: OpenHikes Terrain's.
        case light

        var shading: ReliefShading.Look {
            switch self {
            case .dark: .dark
            case .light: .light
            }
        }

        var contours: ReliefContours.Look? {
            switch self {
            case .dark: .dark
            case .light: .light
            }
        }
    }

    let heights: ReliefHeights
    let shading: ReliefShading.Look
    /// The lines of equal height drawn over the shading, or `nil` for none.
    let contours: ReliefContours.Look?
    /// What the lines are spaced in and their heights written in: the
    /// reader's, as a summit's height on the map is.
    let unit: ReliefContours.Unit

    init(
        heights: ReliefHeights,
        shading: ReliefShading.Look,
        contours: ReliefContours.Look?,
        unit: ReliefContours.Unit = .meters
    ) {
        self.heights = heights
        self.shading = shading
        self.contours = contours
        self.unit = unit
    }

    init(heights: ReliefHeights, style: Style, unit: ReliefContours.Unit = .meters) {
        self.init(heights: heights, shading: style.shading, contours: style.contours, unit: unit)
    }
}

nonisolated extension VectorTilePainter {
    /// Draws the relief, and hands back the lines that may carry their
    /// heights on this tile, for the names' turn
    /// (``VectorTileContourFigures``): they are traced once, here.
    func paintRelief() -> [VectorTileContourFigures.Line] {
        guard let relief else { return [] }
        // Pixels of this picture to a sample of the heights.
        let scale = CGFloat(VectorTileRasterizer.pixelSize) / CGFloat(relief.heights.side)
        if let picture = ReliefShading.picture(of: relief.heights, look: relief.shading) {
            let ground = relief.shading.ceiling == nil ? [] : pixels()
            let origin = -CGFloat(relief.heights.margin) * scale
            let size = CGFloat(relief.heights.width) * scale
            let side = CGFloat(VectorTileRasterizer.pixelSize)
            context.saveGState()
            context.interpolationQuality = .high
            // The picture's rows run up; the tile's down.
            context.translateBy(x: 0, y: side)
            context.scaleBy(x: 1, y: -1)
            context.draw(picture, in: CGRect(x: origin, y: side - origin - size, width: size, height: size))
            context.restoreGState()
            if let ceiling = relief.shading.ceiling, !ground.isEmpty { holdLight(over: ground, below: ceiling) }
        }
        guard let look = relief.contours else { return [] }
        return paintContours(of: relief.heights, look: look, counted: relief.unit, scale: scale)
    }

    /// A copy of the picture's pixels as they are, where they can be read
    /// as ``ReliefShading/holdLight(_:over:width:height:bytesPerRow:below:)``
    /// reads them, as the tile's own picture can: none for any other kind
    /// of context, whose light is left as the shading drew it.
    private func pixels() -> [UInt8] {
        let alpha = CGImageAlphaInfo(rawValue: context.bitmapInfo.rawValue & CGBitmapInfo.alphaInfoMask.rawValue)
        let order = context.bitmapInfo.rawValue & CGBitmapInfo.byteOrderMask.rawValue
        guard let data = context.data,
              context.bitsPerComponent == 8, context.bitsPerPixel == 32,
              context.colorSpace?.model == .rgb,
              alpha == .noneSkipLast || alpha == .premultipliedLast,
              order == 0 || order == CGBitmapInfo.byteOrder32Big.rawValue
        else { return [] }
        return Array(UnsafeRawBufferPointer(start: data, count: context.bytesPerRow * context.height))
    }

    /// Holds the light just laid under `ceiling`, against `ground`, the
    /// pixels before it (``ReliefShading/holdLight(_:over:width:height:bytesPerRow:below:)``).
    private func holdLight(over ground: [UInt8], below ceiling: Double) {
        guard let data = context.data else { return }
        let lit = UnsafeMutableRawBufferPointer(start: data, count: ground.count)
        ground.withUnsafeBytes { ground in
            ReliefShading.holdLight(
                lit,
                over: ground,
                width: context.width,
                height: context.height,
                bytesPerRow: context.bytesPerRow,
                below: ceiling
            )
        }
    }

    private func paintContours(
        of heights: ReliefHeights,
        look: ReliefContours.Look,
        counted heightUnit: ReliefContours.Unit,
        scale: CGFloat
    ) -> [VectorTileContourFigures.Line] {
        guard let interval = look.interval(atZoom: z, in: heightUnit) else { return [] }
        let lines = ReliefContours.lines(of: heights, every: interval.every, indexEvery: interval.index)
        // A sample's middle is half a sample into it, and the first of the
        // tile's own is the margin's width in.
        let shift = (0.5 - CGFloat(heights.margin)) * scale
        var transform = CGAffineTransform(translationX: shift, y: shift).scaledBy(x: scale, y: scale)
        for (path, line) in [(lines.plain, look.plain), (lines.index, look.index)] {
            guard let placed = path.copy(using: &transform) else { continue }
            context.saveGState()
            context.addPath(placed)
            context.setStrokeColor(palette.color(line.color, as: .line))
            context.setAlpha(line.alpha)
            context.setLineWidth(line.width.value(at: z) * unit)
            context.setLineJoin(.round)
            context.setLineCap(.round)
            context.strokePath()
            context.restoreGState()
        }
        return VectorTileContourFigures.lines(lines.runs, on: target, placed: transform, in: heightUnit)
    }
}
