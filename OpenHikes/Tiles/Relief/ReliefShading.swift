//
//  ReliefShading.swift
//  OpenHikes
//
//  The light and shadow a tile's ground is drawn with, worked out from its
//  heights (``ReliefHeights``): a see-through picture over the tile's ground
//  and under its water, roads and names.
//
//  A slope is lit by how squarely it faces the light, against level ground,
//  which takes no tint: a plain, a lake and a tile with no heights are the map
//  without relief. Two surfaces are lit and mixed (``Look/broadShare``): the
//  ground as it is, which alone would be all gullies, and smoothed to its
//  ranges, which alone would be soft hills.
//
//  One pixel a sample, the margin's included, so the tile beside this one comes
//  to the same pixels along their edge. Black and white at some opacity rather
//  than a blend mode, so a palette's colors can be chosen for what the shading
//  does to them.
//

import CoreGraphics
import Foundation

nonisolated enum ReliefShading {
    // swiftlint:disable no_magic_numbers
    /// How a map's relief looks.
    struct Look: Sendable, Hashable {
        /// Where the light comes from, in degrees clockwise from north. The
        /// north-west: lit from the south-east, a mountain reads as a pit.
        var azimuth: Double = 315
        /// How high it stands, in degrees above the horizon.
        var altitude: Double = 45
        /// The deepest shadow and the brightest light: an opaque color each,
        /// and how opaque it is laid at the most.
        var shadow = Tint(red: 0.16, green: 0.18, blue: 0.21, strength: 0.36)
        var light = Tint(red: 1.00, green: 0.99, blue: 0.93, strength: 0.55)
        /// How soon a shadow stops deepening with the slope, 0 for never.
        /// Without it a mountain's dark side is one black shape, and what is
        /// drawn on it is lost.
        var knee: Double = 1.5
        /// The opacity of the shadow added on a wall whichever way it faces, so
        /// the lit side of a mountain keeps a shape.
        var steepness: Double = 0.06
        /// The share of the light that is ``ReliefHeights/broad``'s.
        var broadShare: Double = 0.45
        /// How many times steeper than it is the ground is lit as, from the
        /// shallowest shaded zoom on, the last for every closer one. More the
        /// wider the tile, where a range's slopes are a few pixels long.
        var exaggeration: [Double] = [1.8, 1.6, 1.45, 1.3, 1.2]
        /// The lightness the light never lifts the ground to, as WCAG's
        /// relative luminance, or `nil` for none. No one strength does it: the
        /// lightest ground meets the water in the faintest light, and a wood
        /// needs much more to be seen lit.
        var ceiling: Double?

        func exaggeration(atZoom zoom: Int) -> Double {
            let index = min(max(zoom - ReliefHeights.minimumZoom, 0), exaggeration.count - 1)
            return exaggeration.isEmpty ? 1 : exaggeration[index]
        }

        /// The light map's: a wood in shadow is still a green, and the names on
        /// it still read.
        static let light = Self()

        /// The dark map's. Nearly black ground has little for a shadow to take,
        /// so most of a mountain's shape is in its light: warm and thin, or a
        /// lit wood is a mist. Its ceiling is 1.2:1 under the dark map's water,
        /// the darkest of the lighter things drawn over the ground, so a stream
        /// and a street are found on every lit slope.
        static let dark = Self(
            shadow: Tint(red: 0.02, green: 0.03, blue: 0.04, strength: 0.36),
            light: Tint(red: 1.00, green: 0.96, blue: 0.84, strength: 0.18),
            ceiling: 0.055
        )
    }
    // swiftlint:enable no_magic_numbers

    struct Tint: Sendable, Hashable {
        var red: Double
        var green: Double
        var blue: Double
        var strength: Double
    }

    /// The shading of `heights` as a picture, one pixel a sample, the first row
    /// the northernmost.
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
    /// For each sample, how much lighter (above 0, to 1) or darker (below 0, to
    /// −1) than level ground it is, and how steep, 0 to 1. `nan` on the
    /// outermost samples, which lack a neighbor, and wherever a height is
    /// missing.
    static func light(of heights: ReliefHeights, look: Look) -> [(shade: Float, steep: Float)] {
        let width = heights.width
        let exaggeration = Float(look.exaggeration(atZoom: heights.tile.z))
        let sun = Sun(look)
        let fine = Surface(heights.heights, width: width)
        let broadShare = Float(look.broadShare)
        let broad = broadShare > 0 ? Surface(heights.broad, width: width) : nil
        var result = [(shade: Float, steep: Float)](repeating: (.nan, 0), count: width * width)
        for row in 1..<width - 1 {
            let run = exaggeration / (2 * heights.metersPerSample[row])
            for column in 1..<width - 1 {
                let index = row * width + column
                let slope = fine.slope(at: index, run: run)
                // A slope is read off a sample's neighbors, so the sample's own
                // height is asked about too.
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

    private struct Surface {
        let heights: [Float]
        let width: Int

        init(_ heights: [Float], width: Int) {
            self.heights = heights
            self.width = width
        }

        /// How fast the ground rises eastward and southward at `index`: the
        /// rise between its two neighbors each way, times `run`.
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

        /// A slope's light against level ground's: −1 where none falls on it, 0
        /// where it is level, 1 where it faces the light squarely.
        func shade(_ slope: (east: Float, south: Float)) -> Float {
            let length = (1 + slope.east * slope.east + slope.south * slope.south).squareRoot()
            let lit = max((up - slope.east * east - slope.south * south) / length, 0)
            return lit < up ? (lit - up) / up : (lit - up) / (1 - up)
        }

        private static let halfTurn: Double = 180
    }
}

// MARK: - The light under a ceiling

// swiftlint:disable no_magic_numbers
nonisolated extension ReliefShading {
    /// Takes back what of the light on `lit` would lift a pixel to `ceiling`,
    /// by what the pixel was in `ground` before the relief was laid. It keeps
    /// what fits the room between the two (``eased(_:into:)``): a dark wood
    /// nearly all its light, a pixel lighter than the ceiling none. A pixel the
    /// relief darkened is left as it is. Both pictures are sRGB, a byte a
    /// channel and four a pixel, red first.
    static func holdLight(
        _ lit: UnsafeMutableRawBufferPointer,
        over ground: UnsafeRawBufferPointer,
        width: Int,
        height: Int,
        bytesPerRow: Int,
        below ceiling: Double
    ) {
        guard width > 0, height > 0, bytesPerRow >= width * bytesPerPixel,
              lit.count >= bytesPerRow * height, ground.count >= bytesPerRow * height
        else { return }
        for row in 0..<height {
            for column in 0..<width {
                let offset = row * bytesPerRow + column * bytesPerPixel
                let before = luminance(ground, at: offset)
                let after = luminance(UnsafeRawBufferPointer(lit), at: offset)
                guard after > before else { continue }
                let lift = after - before
                // Luminance is convex along a straight mix of two colors in
                // sRGB, so a share of the light gives at most that share of its
                // lift.
                let share = eased(lift, into: ceiling - before) / lift
                let from = SIMD3(Double(ground[offset]), Double(ground[offset + 1]), Double(ground[offset + 2]))
                let to = SIMD3(Double(lit[offset]), Double(lit[offset + 1]), Double(lit[offset + 2]))
                let mixed = from + (to - from) * share
                write(mixed.rounded(.toNearestOrAwayFromZero), to: lit, at: offset)
                // Rounded to the nearest, a byte can pass the room; rounded
                // down, none can.
                if luminance(UnsafeRawBufferPointer(lit), at: offset) >= ceiling {
                    write(mixed.rounded(.down), to: lit, at: offset)
                }
            }
        }
    }

    /// How much of `lift` a pixel keeps with `room` left under the ceiling: all
    /// of it up to half the room, then less and less, never past the room.
    static func eased(_ lift: Double, into room: Double) -> Double {
        guard room > 0 else { return 0 }
        let whole = room / 2
        guard lift > whole else { return lift }
        return whole - whole * expm1(-(lift - whole) / whole)
    }

    private static func write(_ color: SIMD3<Double>, to pixels: UnsafeMutableRawBufferPointer, at offset: Int) {
        pixels[offset] = UInt8(color.x)
        pixels[offset + 1] = UInt8(color.y)
        pixels[offset + 2] = UInt8(color.z)
    }

    /// WCAG's relative luminance of the pixel at `offset`.
    static func luminance(_ pixels: UnsafeRawBufferPointer, at offset: Int) -> Double {
        let linear = linearChannels
        return 0.2126 * linear[Int(pixels[offset])]
            + 0.7152 * linear[Int(pixels[offset + 1])]
            + 0.0722 * linear[Int(pixels[offset + 2])]
    }

    /// Each of a byte's 256 values as the light it stands for.
    private static let linearChannels: [Double] = (0...255).map { value in
        let encoded = Double(value) / 255
        return encoded <= 0.04045 ? encoded / 12.92 : pow((encoded + 0.055) / 1.055, 2.4)
    }
}
// swiftlint:enable no_magic_numbers
