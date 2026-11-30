//
//  VectorTilePointsTests+Halos.swift
//  OpenHikesTests
//
//  A wrapped point name's halos against the letters of the line above:
//  Carto pulls the lines together, so the second line's halo reaches the
//  first line's descenders, and only drawing every halo first keeps them.
//

import CoreGraphics
import Foundation
@testable import OpenHikes
import RealModule
import Testing

extension VectorTilePointsTests {
    @Test("a wrapped name's halo never covers a letter of the line above it")
    func haloUnderTheLineAbove() throws {
        let side = CGFloat(VectorTileRasterizer.pixelSize)
        let unit: CGFloat = 2
        let points = try Self.haloCandidates(on: VectorTileAddress(z: 17, x: 72_491, y: 45_826))
        let style = try #require(points.first?.look.text)
        var room = VectorTilePoints.Room(bounds: CGRect(x: 0, y: 0, width: side, height: side), taken: [])
        var fonts = LabelFonts(language: "en")
        let names = VectorTilePoints.Names(points, unit: unit, room: &room, fonts: &fonts)
        let frame = try #require(names.frames.first)

        // The same lines set by hand, to draw the first one's letters alone
        // and the old order, a line at a time, halo then ink.
        let font = fonts.font(size: style.size * unit, face: style.face)
        let stack = InkedLines(
            ["Berghütte", "Ötztal"].map { line in
                InkedText(
                    line,
                    font: font,
                    color: style.color,
                    unit: unit,
                    halo: style.halo,
                    haloWidth: style.haloRadius
                )
            },
            spacing: style.lineSpacing * unit
        )
        let baselines = stack.baselines(in: frame)
        #expect(stack.size.height.isApproximatelyEqual(to: frame.height, absoluteTolerance: 0.001))

        let alone = Self.drawn(side: Int(side)) { context in
            stack.lines[0].drawInk(at: baselines[0], context: context)
        }
        let lineAtATime = Self.drawn(side: Int(side)) { context in
            for (line, baseline) in zip(stack.lines, baselines) {
                line.drawHalo(at: baseline, context: context)
                line.drawInk(at: baseline, context: context)
            }
        }
        let drawn = Self.drawn(side: Int(side)) { context in names.draw(into: context) }

        // Only the pixels the letters cover whole: an edge's share of ink
        // shows its own line's halo through it, in either order.
        let letters = alone.indices.filter { alone[$0].alpha == UInt8.max && Self.isInk(alone[$0]) }
        #expect(!letters.isEmpty)
        // The second line's halo does reach the first line's letters: drawn
        // a line at a time, it covers some of them.
        #expect(letters.contains { lineAtATime[$0].red >= Self.full })
        #expect(letters.allSatisfy { Self.isInk(drawn[$0]) })
    }

    // MARK: Helpers

    /// A name that breaks after its first word, its ink blue under a red
    /// halo wider than the gap Carto's negative spacing leaves.
    private static func haloCandidates(on tile: VectorTileAddress) throws -> [VectorTilePoints.Candidate] {
        let name = """
        {"field": "name", "size": 12, "fill": "#0000FF", "halo": "#FF0000", "haloRadius": 4, "dy": 0,
        "wrapWidth": 1, "lineSpacing": -4, "face": "regular"}
        """
        let fuel = """
        {"kind": "fuel", "feature": "amenity_fuel", "lowPriority": false, "bands": [{"from": 15, "to": 19,
        "icons": [{"asset": "pump", "fill": "#FF0000", "width": 14, "height": 14}], "text": \(name)}]}
        """
        let json = #"{"source": "openstreetmap-carto test", "restrictedAccess": [], "#
            + #""areaLimit": 768000, "entries": ["# + fuel + "]}"
        let style = try VectorTilePointStyle(json: Data(json.utf8))
        let grid = VectorTileFixture.grid
        let hut = VectorTileFixture.Feature(
            type: .point,
            properties: ["kind": .string("fuel"), "name": .string("Berghütte Ötztal")],
            geometry: VectorTileFixture.points([(grid / 2, grid / 2)])
        )
        return VectorTilePoints.candidates(
            in: try VectorTileFixture.decoded([.init(name: "pois", features: [hut])]),
            source: tile,
            target: tile,
            language: "en",
            height: VectorTileFixture.height,
            style: style
        )
    }

    private struct Pixel {
        let red: UInt8
        let green: UInt8
        let blue: UInt8
        let alpha: UInt8
    }

    /// A channel the ink fills, and one it leaves dark.
    private static let full: UInt8 = 200
    private static let dark: UInt8 = 40
    private static let channels = 4

    private static func isInk(_ pixel: Pixel) -> Bool {
        pixel.blue >= full && pixel.red <= dark && pixel.green <= dark
    }

    /// Each pixel of a transparent square of `side` that `draw` drew into,
    /// its y running down as a tile's does.
    private static func drawn(side: Int, _ draw: (CGContext) -> Void) -> [Pixel] {
        var bytes = [UInt8](repeating: 0, count: side * side * channels)
        bytes.withUnsafeMutableBytes { buffer in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(
                      data: buffer.baseAddress,
                      width: side,
                      height: side,
                      bitsPerComponent: 8,
                      bytesPerRow: side * channels,
                      space: space,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  )
            else { return }
            context.translateBy(x: 0, y: CGFloat(side))
            context.scaleBy(x: 1, y: -1)
            context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
            context.setLineJoin(.round)
            draw(context)
        }
        return stride(from: 0, to: bytes.count, by: channels).map { index in
            Pixel(red: bytes[index], green: bytes[index + 1], blue: bytes[index + 2], alpha: bytes[index + 3])
        }
    }
}
