//
//  ElevationSquareFile.swift
//  OpenHikes
//
//  One square of heights, as the tile server holds it. ``ElevationSquareGrid``
//  says which posts it holds. Also compiled by `Scripts/trail-cells.sh`:
//  imports Foundation only.
//
//  - **Whole meters.** Copernicus states an accuracy of a few meters, so a
//    fraction is noise. Half meters made the world 27% larger.
//  - **Each post is written as its distance from the plane through its three
//    neighbors**, `west + north − north-west`, or from the one neighbor it has
//    along an edge. The differences are zigzagged and go in as two planes,
//    every low byte and then every high byte, after the rows and columns, and
//    ``PackedEnvelope`` deflates it all. On four tiles the plane made
//    mountains, which are most of the bytes, 10 to 13% smaller than a
//    difference from the western post alone.
//  - **The arithmetic wraps at 16 bits, both ways**, so a post with no height
//    is a difference like any other and every square reads back exactly.
//  - **``ElevationSquareFile/unknown`` is a post with no height**, on ground
//    whose heights Copernicus withholds
//    (`Scripts/lib/trail-cells/ElevationBuild.swift`). A height read from any
//    such post is no height, never a guess.
//

import Foundation

nonisolated struct ElevationSquareFile: Equatable, Sendable {
    static let formatVersion: UInt8 = 1

    static let unknown = Int16.min

    /// North to south.
    let rows: Int
    /// West to east.
    let columns: Int
    /// Every post's height in whole meters, row by row from the north-west
    /// post, or ``unknown``.
    let heights: [Int16]

    /// - Precondition: `heights` holds `rows × columns` posts.
    init(rows: Int, columns: Int, heights: [Int16]) {
        precondition(rows > 0 && columns > 0 && heights.count == rows * columns, "a square holds every post")
        self.rows = rows
        self.columns = columns
        self.heights = heights
    }

    /// The height of the post at `index`, or `nil` for one with none.
    func height(at index: Int) -> Double? {
        let height = heights[index]
        return height == Self.unknown ? nil : Double(height)
    }

    /// Whether every post is at sea level: such a square is left out of the
    /// archive.
    var isSeaLevel: Bool { heights.allSatisfy { $0 == 0 } }

    private static let magic: [UInt8] = Array("OHEL".utf8)
    private static let planeCount = 2
    private static let byteBits = 8
    private static let byteMask: UInt16 = 0xFF
}

// MARK: - Writing

nonisolated extension ElevationSquareFile {
    func encoded() -> Data {
        PackedEnvelope.file(magic: Self.magic, version: Self.formatVersion, body: encodedBody())
    }

    /// The body before the envelope packs it: the size, then the two planes.
    func encodedBody() -> Data {
        let count = heights.count
        var body = Data(PackedVarint.bytes(of: UInt64(rows)))
        body.append(contentsOf: PackedVarint.bytes(of: UInt64(columns)))
        var planes = [UInt8](repeating: 0, count: count * Self.planeCount)
        heights.withUnsafeBufferPointer { posts in
            for index in 0..<count {
                let residual = posts[index] &- Self.predicted(index, in: posts, columns: columns)
                let zigzag = UInt16(bitPattern: (residual &<< 1) ^ (residual >> 15))
                planes[index] = UInt8(zigzag & Self.byteMask)
                planes[count + index] = UInt8(zigzag >> Self.byteBits)
            }
        }
        body.append(contentsOf: planes)
        return body
    }

    /// What the posts already written say the post at `index` is.
    private static func predicted(_ index: Int, in posts: UnsafeBufferPointer<Int16>, columns: Int) -> Int16 {
        let column = index % columns
        switch (index < columns, column == 0) {
        case (true, true): return 0
        case (true, false): return posts[index - 1]
        case (false, true): return posts[index - columns]
        case (false, false): return posts[index - 1] &+ posts[index - columns] &- posts[index - columns - 1]
        }
    }
}

// MARK: - Reading

nonisolated extension ElevationSquareFile {
    /// Reads a square. Bytes that are not one throw: they came over a network.
    init(decoding file: Data) throws {
        let body = try PackedEnvelope.body(of: file, magic: Self.magic, version: Self.formatVersion)
        var reader = PackedReader(bytes: body)
        let rows = try reader.readCount(atMost: Self.maximumSide)
        let columns = try reader.readCount(atMost: Self.maximumSide)
        let count = rows * columns
        let planes = reader.remainder
        guard rows > 0, columns > 0, planes.count == count * Self.planeCount else {
            throw PackedFileError.corrupt
        }
        var heights = [Int16](repeating: 0, count: count)
        heights.withUnsafeMutableBufferPointer { posts in
            planes.withUnsafeBufferPointer { planes in
                for index in 0..<count {
                    let zigzag = UInt16(planes[index]) | UInt16(planes[count + index]) << Self.byteBits
                    let residual = Int16(bitPattern: (zigzag >> 1) ^ (0 &- (zigzag & 1)))
                    posts[index] = residual &+ Self.predicted(index, in: UnsafeBufferPointer(posts), columns: columns)
                }
            }
        }
        self.init(rows: rows, columns: columns, heights: heights)
    }

    /// The most posts a side can have: Copernicus' rows of a tile.
    private static let maximumSide = ElevationSquareGrid.postsPerDegreeOfLatitude
}
