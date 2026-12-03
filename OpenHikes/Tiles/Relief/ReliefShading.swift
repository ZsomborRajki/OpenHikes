//
//  ReliefShading.swift
//  OpenHikes
//
//  The light and shadow a tile's ground is drawn with, worked out from its
//  heights (``ReliefHeights``): a picture laid over the tile's ground and
//  under its water, roads and names, see-through wherever the ground is
//  level, darker on the slopes that face away from the light and lighter on
//  the ones that face it.
//
//  ## The light
//
//  From the north-west, halfway up the sky, where every shaded map has it:
//  lit from the south-east, a mountain reads as a pit. A slope's light is
//  how squarely it faces that way (Lambert's cosine), measured against level
//  ground under the same light, which is left exactly as it was drawn: a
//  plain, a lake and the sea take no tint, and a tile with no heights at all
//  is the map without relief.
//
//  Two surfaces are lit and their light is mixed (``Look/broadShare``): the
//  ground as it is, and the ground smoothed until only the ranges are left.
//  The first alone draws every gully and leaves a mountain a texture; the
//  second alone draws soft hills with nothing on them. Together a mountain
//  is one lit side and one dark side, with its ribs still on both.
//
//  A steep slope is also darkened a little whichever way it faces
//  (``Look/steepness``), so the lit side of a mountain still has a shape,
//  rather than the one flat brightness Lambert gives everything that faces
//  the light.
//
//  ## Steeper than it is
//
//  The heights are multiplied before they are lit (``Look/exaggeration``),
//  more the wider the tile: seen from a hundred kilometres the Alps'
//  slopes are a few pixels long, and lit true to scale they would be a
//  faint texture.
//
//  ## The picture
//
//  One pixel a sample, the margin's included, so the painter can scale it
//  up to the tile with a smooth filter and the tile beside this one comes
//  to the same pixels along their edge. Black and white at some opacity
//  rather than a blend mode, so what the shading does to a color is one
//  multiplication the palette's colors can be chosen for. A dark map's
//  shading is the same picture in other tints (``Look/dark``).
//

import CoreGraphics
import Foundation

nonisolated enum ReliefShading {
    // swiftlint:disable no_magic_numbers
    /// How a map's relief looks. Every figure is named by the property it
    /// is the value of.
    struct Look: Sendable, Hashable {
        /// Where the light comes from, in degrees clockwise from north.
        var azimuth: Double = 315
        /// How high it stands, in degrees above the horizon.
        var altitude: Double = 45
        /// What the deepest shadow and the brightest light are, each as an
        /// opaque color, and how opaque each is laid at the most.
        var shadow = Tint(red: 0.16, green: 0.18, blue: 0.21, strength: 0.36)
        var light = Tint(red: 1.00, green: 0.99, blue: 0.93, strength: 0.55)
        /// How soon a shadow stops deepening with the slope: 0 for in
        /// proportion to the light a slope has lost, more for a rock wall
        /// little darker than a steep wood. Without it a mountain's dark
        /// side is one black shape, and what is drawn on it is lost.
        var knee: Double = 1.5
        /// How much darker a slope is for being steep, whichever way it
        /// faces: the opacity of the shadow added on a wall.
        var steepness: Double = 0.06
        /// The share of the light that is the smoothed ground's
        /// (``ReliefHeights/broad``).
        var broadShare: Double = 0.45
        /// How many times steeper than it is the ground is lit as, from the
        /// shallowest shaded zoom on: the last figure stands for every
        /// closer zoom.
        var exaggeration: [Double] = [1.8, 1.6, 1.45, 1.3, 1.2]

        /// How many times steeper than it is the ground is lit as, at
        /// `zoom`.
        func exaggeration(atZoom zoom: Int) -> Double {
            let index = min(max(zoom - ReliefHeights.minimumZoom, 0), exaggeration.count - 1)
            return exaggeration.isEmpty ? 1 : exaggeration[index]
        }

        /// The light map's: soft enough that a wood in shadow is still a
        /// green and the names on it still read.
        static let light = Self()

        /// The dark map's. Ground that is nearly black has little for a
        /// shadow to take, so most of a mountain's shape is in its light: a
        /// warm one laid thin, which leaves a lit wood a green rather than
        /// a mist, and a lit slope darker than a street that crosses it.
        /// The shadow is nearly black and no stronger than the light map's,
        /// so a wood in shadow is still told from the rock above it.
        static let dark = Self(
            shadow: Tint(red: 0.02, green: 0.03, blue: 0.04, strength: 0.36),
            light: Tint(red: 1.00, green: 0.96, blue: 0.84, strength: 0.18)
        )
    }
    // swiftlint:enable no_magic_numbers

    struct Tint: Sendable, Hashable {
        var red: Double
        var green: Double
        var blue: Double
        var strength: Double
    }

    /// The shading of `heights` as a picture, one pixel a sample, the first
    /// row the northernmost; `nil` if none could be made.
    static func picture(of heights: ReliefHeights, look: Look = .light) -> CGImage? {
        let width = heights.width
        let light = light(of: heights, look: look)
        var pixels = [UInt8](repeating: 0, count: width * width * bytesPerPixel)
        for index in 0..<width * width {
            let (shade, steep) = light[index]
            guard !shade.isNaN else { continue }
            let tint: Tint
            let opacity: Double
            if shade < 0 {
                tint = look.shadow
                var depth = Double(-shade)
                if look.knee > 0 { depth = (1 - exp(-look.knee * depth)) / (1 - exp(-look.knee)) }
                opacity = depth * tint.strength + Double(steep) * look.steepness
            } else {
                tint = look.light
                opacity = Double(shade) * tint.strength - Double(steep) * look.steepness
                if opacity < 0 {
                    // Steep enough that its darkening outweighs its light.
                    write(look.shadow, opacity: -opacity, to: &pixels, at: index)
                    continue
                }
            }
            write(tint, opacity: opacity, to: &pixels, at: index)
        }
        return image(pixels, width: width)
    }

    private static func write(_ tint: Tint, opacity: Double, to pixels: inout [UInt8], at index: Int) {
        let alpha = min(max(opacity, 0), 1)
        let offset = index * bytesPerPixel
        let full = Double(UInt8.max)
        pixels[offset] = UInt8((tint.red * alpha * full).rounded())
        pixels[offset + 1] = UInt8((tint.green * alpha * full).rounded())
        pixels[offset + 2] = UInt8((tint.blue * alpha * full).rounded())
        pixels[offset + 3] = UInt8((alpha * full).rounded())
    }

    private static let bytesPerPixel = 4

    private static func image(_ pixels: [UInt8], width: Int) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let provider = CGDataProvider(data: Data(pixels) as CFData)
        else { return nil }
        return CGImage(
            width: width,
            height: width,
            bitsPerComponent: 8,
            bitsPerPixel: 8 * bytesPerPixel,
            bytesPerRow: width * bytesPerPixel,
            space: space,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        )
    }
}

// MARK: - The light on a surface

nonisolated extension ReliefShading {
    /// For each sample, how much lighter (above 0, to 1) or darker (below
    /// 0, to −1) than level ground it is, and how steep, 0 to 1. `nan` on
    /// the outermost samples, which have no neighbor to read a slope from,
    /// and wherever a height is missing.
    static func light(of heights: ReliefHeights, look: Look) -> [(shade: Float, steep: Float)] {
        let width = heights.width
        let exaggeration = Float(look.exaggeration(atZoom: heights.tile.z))
        let sun = Sun(look)
        let fine = Surface(heights.heights, width: width)
        let broadShare = Float(look.broadShare)
        let broad = broadShare > 0 ? Surface(heights.broad, width: width) : nil
        var result = [(shade: Float, steep: Float)](repeating: (.nan, 0), count: width * width)
        for row in 1..<width - 1 {
            // Twice the ground between samples, under the rise it is across.
            let run = exaggeration / (2 * heights.metersPerSample[row])
            for column in 1..<width - 1 {
                let index = row * width + column
                let slope = fine.slope(at: index, run: run)
                // A slope is read off a sample's neighbors, so ground with no
                // height of its own is asked about too.
                guard !fine.heights[index].isNaN, !slope.east.isNaN, !slope.south.isNaN else { continue }
                var shade = sun.shade(slope)
                if let broad {
                    let wide = broad.slope(at: index, run: run)
                    if !wide.east.isNaN, !wide.south.isNaN {
                        shade += (sun.shade(wide) - shade) * broadShare
                    }
                }
                let rise = slope.east * slope.east + slope.south * slope.south
                let steep = 1 - 1 / (1 + rise).squareRoot()
                result[index] = (shade, steep)
            }
        }
        return result
    }

    /// Heights as a surface whose slope can be read.
    private struct Surface {
        let heights: [Float]
        let width: Int

        init(_ heights: [Float], width: Int) {
            self.heights = heights
            self.width = width
        }

        /// How fast the ground rises eastward and southward at `index`, the
        /// rise between its two neighbors each way times `run`.
        func slope(at index: Int, run: Float) -> (east: Float, south: Float) {
            (
                (heights[index + 1] - heights[index - 1]) * run,
                (heights[index + width] - heights[index - width]) * run
            )
        }
    }

    /// The light's direction, and level ground's share of it.
    private struct Sun {
        let east: Float
        let south: Float
        let up: Float

        init(_ look: Look) {
            let azimuth = look.azimuth * .pi / Self.halfTurn
            let altitude = look.altitude * .pi / Self.halfTurn
            east = Float(sin(azimuth) * cos(altitude))
            south = Float(-cos(azimuth) * cos(altitude))
            up = Float(sin(altitude))
        }

        /// A slope's light against level ground's: −1 where none falls on
        /// it, 0 where it is level, 1 where it faces the light squarely.
        func shade(_ slope: (east: Float, south: Float)) -> Float {
            let length = (1 + slope.east * slope.east + slope.south * slope.south).squareRoot()
            let lit = max((up - slope.east * east - slope.south * south) / length, 0)
            return lit < up ? (lit - up) / up : (lit - up) / (1 - up)
        }

        private static let halfTurn: Double = 180
    }
}
