//
//  VectorTileFixture.swift
//  OpenHikesTests
//
//  Mapbox Vector Tiles written in code, so a suite states the tile it reads
//  rather than shipping a binary one: layers of features with properties and
//  geometry, encoded the way the tile server's tiles are, features before the
//  keys and values their tags index.
//

import CoreGraphics
import Foundation
@testable import OpenHikes
import Testing
import UIKit

nonisolated enum VectorTileFixture {
    /// A property value as it goes on the wire, including the kinds the reader
    /// folds into a number.
    enum Value: Equatable {
        case bool(Bool)
        case double(Double)
        case float(Float)
        case int(Int64)
        case sint(Int64)
        case string(String)
        case uint(UInt64)
    }

    struct Feature {
        var type: MapboxVectorTile.GeometryType
        var properties: [String: Value] = [:]
        var geometry: [UInt32]
        /// The feature's id on the wire, where it has one.
        var id: UInt64?
    }

    struct Layer {
        var name: String
        var extent = MapboxVectorTile.defaultExtent
        var features: [Feature]
    }

    static let grid = MapboxVectorTile.defaultExtent

    /// Land over the whole grid, the ground most suites draw on.
    static let land = Layer(name: "earth", features: [
        .init(
            type: .polygon,
            properties: ["kind": .string("earth")],
            geometry: rectangle(x: 0...grid, y: 0...grid)
        ),
    ])

    /// A tile of nothing but ``land``, as the tile server sends one.
    static let landTile = data([land])

    static func data(_ layers: [Layer]) -> Data {
        var tile = ProtobufWriter()
        for layer in layers { tile.message(3, encode(layer)) }
        return Data(tile.bytes)
    }

    /// Every layer and property the rasterizer reads, as it reads them for a
    /// reader of `language`.
    static func decoded(_ layers: [Layer], language: String = "en") throws -> MapboxVectorTile {
        try MapboxVectorTile(
            data: data(layers),
            layerNames: VectorTileRasterizer.layerNames,
            propertyKeys: VectorTileRasterizer.propertyKeys(language: language)
        )
    }

    /// A height as a test reads one, the same in every locale.
    static func height(_ meters: Double) -> String {
        "\(Int(meters.rounded())) m"
    }

    /// `lines` named on the tile `target`, `bounds` on its picture, where
    /// `taken` is taken already: how many names stand on it, and the room
    /// taken once they do.
    static func lineNames(
        _ lines: [VectorTileLineLabels.NamedLine],
        on target: VectorTileAddress,
        in bounds: CGRect,
        language: String,
        taken: [CGRect] = []
    ) -> (count: Int, boxes: [CGRect]) {
        var room = VectorTilePoints.Room(bounds: bounds, taken: taken)
        var fonts = LabelFonts(language: language)
        let layout = VectorTileLineLabels.Layout(lines, target: target, unit: 2, room: &room, fonts: &fonts)
        return (layout.count, room.taken)
    }

    /// `layers`, decoded, drawn as `target` from the archive tile `source`,
    /// in `palette`'s colors.
    static func image(
        _ layers: [Layer],
        from source: VectorTileAddress,
        drawing target: VectorTileAddress,
        palette: VectorTilePalette = .carto
    ) throws -> CGImage? {
        VectorTileRasterizer.image(
            of: try decoded(layers),
            from: source,
            drawing: target,
            language: "en",
            height: height,
            palette: palette
        )
    }

    /// A painter of `layers` on the tile `tile`, over a canvas too small to
    /// read a picture back from: for what a painter works out, not what it
    /// draws.
    static func painter(
        _ layers: [Layer],
        at tile: VectorTileAddress,
        relief: VectorTileRelief? = nil
    ) throws -> VectorTilePainter {
        let decoded = try decoded(layers)
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(
            data: nil,
            width: 8,
            height: 8,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: space,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        return VectorTilePainter(
            context: context,
            reading: decoded.read(at: tile),
            details: VectorTileAreaDetails(decoded),
            language: "en",
            height: height,
            points: .standard,
            palette: .carto,
            relief: relief
        )
    }

    // MARK: Reading a picture

    /// `image`'s pixels, four bytes each, red first and premultiplied, row
    /// by row from the top. A picture that cannot be read fails the test
    /// rather than coming back black. `colorSpace` is sRGB for every picture;
    /// one that is not RGB cannot be read into.
    static func rgba(of image: CGImage, in colorSpace: CFString = CGColorSpace.sRGB) throws -> [UInt8] {
        let space = try #require(CGColorSpace(name: colorSpace))
        var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
        try pixels.withUnsafeMutableBytes { buffer in
            let context = try #require(CGContext(
                data: buffer.baseAddress,
                width: image.width,
                height: image.height,
                bitsPerComponent: 8,
                bytesPerRow: image.width * 4,
                space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return pixels
    }

    /// Whether any pixel of a tile the cache gave is `hex`; no pixel is
    /// where it gave none.
    static func image(_ image: TileImage?, has hex: String) throws -> Bool {
        guard let image else { return false }
        return try self.image(try #require(image.cgImage), has: hex)
    }

    /// Whether any pixel of `image` is `hex`, give or take `tolerance` in
    /// each channel: by default the rounding a color picks up between color
    /// spaces, and more for the ink of a letter, which may cover no pixel
    /// whole.
    static func image(_ image: CGImage, has hex: String, tolerance: Int = 3) throws -> Bool {
        let value = Int(hex.dropFirst(), radix: 16) ?? 0
        let wanted = [(value >> 16) & 0xFF, (value >> 8) & 0xFF, value & 0xFF]
        let pixels = try rgba(of: image)
        return stride(from: 0, to: pixels.count, by: 4).contains { index in
            (0..<3).allSatisfy { abs(Int(pixels[index + $0]) - wanted[$0]) <= tolerance }
        }
    }

    /// Every color in `image` inside `rect`, as `0xRRGGBB`: `rect` is in the
    /// picture's pixels, its y running down as a tile's does.
    static func colors(of image: CGImage, in rect: CGRect) throws -> Set<Int> {
        let pixels = try rgba(of: image)
        var found: Set<Int> = []
        for y in max(Int(rect.minY), 0)..<min(Int(rect.maxY), image.height) {
            for x in max(Int(rect.minX), 0)..<min(Int(rect.maxX), image.width) {
                let index = (y * image.width + x) * 4
                found.insert(Int(pixels[index]) << 16 | Int(pixels[index + 1]) << 8 | Int(pixels[index + 2]))
            }
        }
        return found
    }

    /// `hex` as ``colors(of:in:)`` gives a color.
    static func color(_ hex: String) -> Int {
        Int(hex.dropFirst(), radix: 16) ?? 0
    }

    /// A rectangle of the tile's grid, as the picture's pixels: the part of
    /// a ``VectorTileRasterizer/pixelSize`` picture it covers when the tile
    /// is drawn as itself, drawn in by `inset` pixels to stay off its edge.
    static func pixels(x: ClosedRange<Int>, y: ClosedRange<Int>, inset: CGFloat = 4) -> CGRect {
        let scale = CGFloat(VectorTileRasterizer.pixelSize) / CGFloat(grid)
        return CGRect(
            x: CGFloat(x.lowerBound) * scale,
            y: CGFloat(y.lowerBound) * scale,
            width: CGFloat(x.upperBound - x.lowerBound) * scale,
            height: CGFloat(y.upperBound - y.lowerBound) * scale
        )
        .insetBy(dx: inset, dy: inset)
    }

    // swiftlint:disable no_magic_numbers
    /// A color's relative luminance, as WCAG works it out.
    static func luminance(_ color: CGColor) -> Double {
        guard let rgb = VectorTilePalette.components(of: color)?.rgb else { return .nan }
        let channel = { (shift: UInt32) -> Double in
            let encoded = Double((rgb >> shift) & 0xFF) / 255
            return encoded <= 0.04045 ? encoded / 12.92 : pow((encoded + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(16) + 0.7152 * channel(8) + 0.0722 * channel(0)
    }

    /// WCAG's contrast ratio between two colors, 1 for none to 21.
    static func contrast(_ lhs: CGColor, _ rhs: CGColor) -> Double {
        let (light, dim) = (max(luminance(lhs), luminance(rhs)), min(luminance(lhs), luminance(rhs)))
        return (light + 0.05) / (dim + 0.05)
    }
    // swiftlint:enable no_magic_numbers

    // MARK: Geometry

    /// A rectangle as one clockwise ring, an exterior ring in the tile's
    /// downward grid.
    static func rectangle(x: ClosedRange<Int>, y: ClosedRange<Int>) -> [UInt32] {
        polygon([
            (x.lowerBound, y.lowerBound),
            (x.upperBound, y.lowerBound),
            (x.upperBound, y.upperBound),
            (x.lowerBound, y.upperBound),
        ])
    }

    /// One ring, without its closing point, which `ClosePath` supplies.
    static func polygon(_ ring: [(Int, Int)]) -> [UInt32] {
        steps(ring, firstCommand: moveTo, thenCommand: lineTo) + [command(closePath, count: 1)]
    }

    static func line(_ points: [(Int, Int)]) -> [UInt32] {
        steps(points, firstCommand: moveTo, thenCommand: lineTo)
    }

    /// Several points under one `MoveTo`, as a multipoint is encoded.
    static func points(_ points: [(Int, Int)]) -> [UInt32] {
        var encoded = [command(moveTo, count: points.count)]
        var cursor = (0, 0)
        for point in points {
            encoded += [zigZag(point.0 - cursor.0), zigZag(point.1 - cursor.1)]
            cursor = point
        }
        return encoded
    }

    private static let moveTo: UInt32 = 1
    private static let lineTo: UInt32 = 2
    private static let closePath: UInt32 = 7

    private static func steps(_ points: [(Int, Int)], firstCommand: UInt32, thenCommand: UInt32) -> [UInt32] {
        guard let first = points.first else { return [] }
        var encoded = [command(firstCommand, count: 1), zigZag(first.0), zigZag(first.1)]
        encoded.append(command(thenCommand, count: points.count - 1))
        var cursor = first
        for point in points.dropFirst() {
            encoded += [zigZag(point.0 - cursor.0), zigZag(point.1 - cursor.1)]
            cursor = point
        }
        return encoded
    }

    private static func command(_ id: UInt32, count: Int) -> UInt32 {
        id | UInt32(count) << 3
    }

    private static func zigZag(_ value: Int) -> UInt32 {
        UInt32(truncatingIfNeeded: (value << 1) ^ (value >> (Int.bitWidth - 1)))
    }

    // MARK: Encoding

    private static func encode(_ layer: Layer) -> [UInt8] {
        var keys: [String] = []
        var values: [Value] = []
        var writer = ProtobufWriter()
        writer.varint(15, 2)
        writer.string(1, layer.name)
        for feature in layer.features {
            var tags: [UInt32] = []
            for (key, value) in feature.properties.sorted(by: { $0.key < $1.key }) {
                if !keys.contains(key) { keys.append(key) }
                if !values.contains(value) { values.append(value) }
                tags += [UInt32(keys.firstIndex(of: key) ?? 0), UInt32(values.firstIndex(of: value) ?? 0)]
            }
            var encoded = ProtobufWriter()
            if let id = feature.id { encoded.varint(1, id) }
            encoded.packed(2, tags)
            encoded.varint(3, feature.type.rawValue)
            encoded.packed(4, feature.geometry)
            writer.message(2, encoded.bytes)
        }
        for key in keys { writer.string(3, key) }
        for value in values { writer.message(4, encode(value)) }
        writer.varint(5, UInt64(layer.extent))
        return writer.bytes
    }

    private static func encode(_ value: Value) -> [UInt8] {
        var writer = ProtobufWriter()
        switch value {
        case let .string(string): writer.string(1, string)
        case let .float(float): writer.fixed32(2, float.bitPattern)
        case let .double(double): writer.fixed64(3, double.bitPattern)
        case let .int(int): writer.varint(4, UInt64(bitPattern: int))
        case let .uint(uint): writer.varint(5, uint)
        case let .sint(sint): writer.varint(6, UInt64(bitPattern: (sint << 1) ^ (sint >> (Int64.bitWidth - 1))))
        case let .bool(bool): writer.varint(7, bool ? 1 : 0)
        }
        return writer.bytes
    }
}

/// The protobuf wire format, written.
nonisolated struct ProtobufWriter {
    private(set) var bytes: [UInt8] = []

    mutating func varint(_ field: Int, _ value: UInt64) {
        key(field, wireType: 0)
        append(value)
    }

    mutating func string(_ field: Int, _ value: String) {
        message(field, Array(value.utf8))
    }

    mutating func message(_ field: Int, _ value: [UInt8]) {
        key(field, wireType: 2)
        append(UInt64(value.count))
        bytes += value
    }

    mutating func packed(_ field: Int, _ values: [UInt32]) {
        var packed = Self()
        for value in values { packed.append(UInt64(value)) }
        message(field, packed.bytes)
    }

    mutating func fixed32(_ field: Int, _ value: UInt32) {
        key(field, wireType: 5)
        for shift in stride(from: 0, to: 32, by: 8) { bytes.append(UInt8(truncatingIfNeeded: value >> shift)) }
    }

    mutating func fixed64(_ field: Int, _ value: UInt64) {
        key(field, wireType: 1)
        for shift in stride(from: 0, to: 64, by: 8) { bytes.append(UInt8(truncatingIfNeeded: value >> shift)) }
    }

    private mutating func key(_ field: Int, wireType: UInt64) {
        append(UInt64(field) << 3 | wireType)
    }

    /// The bit that says another byte of the varint follows.
    private static let continues: UInt8 = 0x80

    private mutating func append(_ value: UInt64) {
        var rest = value
        while rest >= UInt64(Self.continues) {
            bytes.append(UInt8(truncatingIfNeeded: rest) | Self.continues)
            rest >>= 7
        }
        bytes.append(UInt8(rest))
    }
}

nonisolated extension MapboxVectorTile {
    /// This tile read as the tile at `target`: the archive's own there, or
    /// a part of the one at `source`.
    func read(at target: VectorTileAddress, from source: VectorTileAddress? = nil) -> VectorTileReading {
        VectorTileReading(tile: self, source: source ?? target, target: target)
    }
}
