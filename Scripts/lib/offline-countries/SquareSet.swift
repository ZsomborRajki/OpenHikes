//
//  SquareSet.swift
//  offline-countries
//
//  The files of squares an area has beside its map: which there are, and how
//  each is cut, read back and added to a build already up. What differs between
//  them is a `SquareSet`: Trails.swift, Elevation.swift, Routing.swift and
//  Places.swift each hold one, with the cover it is cut along and the reasons
//  for its reach.
//
//  **Copied, never rebuilt from an extract of the area.** A square of the
//  planet's build holds everything filed under it, whole, wherever the rest of
//  it lies. One built from an extract would leave out, or cut off, what runs
//  over the border.
//
//  **Every square the file covers is a tile of it.** The world's archive leaves
//  out a square with nothing in it, which the app reads as *nothing here*
//  because the archive is the whole world. A file of part of the world cannot
//  say that by leaving a tile out, so such a square is written as the set's
//  blank. A square with no tile is one the file says nothing about, and the app
//  asks the server for it.
//

import Foundation

/// The squares an outline and a margin reach, by name, and the ground they
/// cover: west, south, east and north, in degrees.
struct SquareCovering {
    let names: [String]
    let bounds: (west: Double, south: Double, east: Double, north: Double)
}

/// One set of squares an area can have a file of. Its archive's list name is
/// also the file's role, the command that adds it, and what its options begin
/// with.
struct SquareSet: Sendable {
    /// Whether the app reads a tile's bytes as a file: the tile is the square
    /// they are for, and the last argument whether they are the blank of a
    /// square the archive has no tile for.
    typealias Reader = @Sendable (Data, SquareArchiveTile, Bool) -> Bool

    let archive: SquareArchive
    /// How far round an area's outline its squares reach, in kilometres.
    let defaultMarginKilometers: Double
    /// What a square the archive has a tile for holds, as the log counts them.
    let contents: String
    /// How many of an area's squares are read back against the source, or
    /// `nil` for every one. A sample where a large country is tens of
    /// thousands of them, because the bucket is read a range at a time.
    let checkedSquares: Int?
    let cover: @Sendable ([Ring], Double) -> SquareCovering
    /// What is written for a square the archive has no tile for, which the
    /// tile server answers with a 204.
    let blank: @Sendable (SquareArchiveTile) -> [UInt8]
    let isReadable: Reader

    var name: String { archive.listName }

    var role: OfflineCountryManifest.Role {
        guard let role = OfflineCountryManifest.Role(rawValue: name) else { Tool.fail("the manifest has no role \(name)") }
        return role
    }

    /// In the order an area's files are listed after its map's.
    static let all = [trails, elevation, routing, places]
}

/// The archive an area's squares of one set are copied from.
struct SquareSource {
    let set: SquareSet
    let extractor: Extractor
    /// Its name on the tile server, which its squares are read back from.
    let name: String
    let marginKilometers: Double
    let metadata: [UInt8]
}

/// An area whose outline reaches no square of a set.
struct CoversNoSquare: Error, CustomStringConvertible {
    let area: String
    let set: String

    var description: String { "\(area) covers no square of the \(set) archive" }
}

// MARK: - Cutting

extension Tool {
    /// How many of the squares read back are also asked of the tile server,
    /// when one is named.
    static let serverCheckedSquares = 12

    /// Cuts the squares of `rings` out of `squares` into
    /// `<id>-<role>-<build>`, reads them back through the app's reader
    /// against the source, and returns the file as the manifest lists it.
    static func cut(
        id: String,
        rings: [Ring],
        build: String,
        from squares: SquareSource,
        into output: URL,
        server: URL?
    ) async throws -> OfflineCountryManifest.File {
        let (set, source) = (squares.set, squares.extractor)
        guard source.header.tileCompression == PMTilesCompression.uncompressed.rawValue else {
            fail("\(squares.name)'s tiles are packed (\(source.header.tileCompression)); a blank square is written as it is")
        }
        let covering = set.cover(rings, squares.marginKilometers)
        guard !covering.names.isEmpty else { throw CoversNoSquare(area: id, set: set.name) }
        var tiles: [UInt64: SquareArchiveTile] = [:]
        for square in covering.names {
            guard let tile = set.archive.tile(named: square) else {
                fail("square \(square) of \(id) is no tile of the \(set.name) archive")
            }
            tiles[PMTilesTileID.id(z: tile.zoom, x: tile.x, y: tile.y)] = tile
        }
        let located = try await source.locate(tiles.keys.sorted())
        let had = Set(located.map(\.id))
        // A blank depends on its row at most, so each row's is made once.
        var blankByRow: [Int: [UInt8]] = [:]
        var filling: [UInt64: [UInt8]] = [:]
        for (tileID, tile) in tiles where !had.contains(tileID) {
            let blank = blankByRow[tile.y] ?? set.blank(tile)
            blankByRow[tile.y] = blank
            filling[tileID] = blank
        }
        let zoom = set.archive.zoom
        let bounds = covering.bounds
        var header = PMTilesHeader()
        header.minimumZoom = UInt8(zoom)
        header.maximumZoom = UInt8(zoom)
        header.bounds = [bounds.west, bounds.south, bounds.east, bounds.north].map { Int32(($0 * 1e7).rounded()) }
        header.center = [(bounds.west + bounds.east) / 2, (bounds.south + bounds.north) / 2]
            .map { Int32(($0 * 1e7).rounded()) }
        header.centerZoom = UInt8(zoom)
        let name = "\(id)-\(set.name)-\(build).pmtiles"
        let url = output.appending(path: name)
        let written = try await source.write(
            located,
            filling: filling,
            to: url,
            header: header,
            metadata: labeled(squares.metadata, country: id, build: build, source: squares.name)
        )
        print("  \(name): \(written.addressed) squares, \(located.count) \(set.contents), \(written.bytes) bytes")
        try await check(
            url,
            tiles: tiles,
            against: squares,
            located: located,
            filling: filling,
            server: server.map { $0.appending(path: squares.name) }
        )
        return OfflineCountryManifest.File(
            role: set.role,
            path: "countries/\(name)",
            byteCount: Int64(written.bytes),
            sha256: try OfflineCountryDigest.sha256(of: url),
            minimumZoom: zoom,
            maximumZoom: zoom
        )
    }

    /// Reads the written file back through the app's own reader: a tile for
    /// every square and no other, and for as many of them as the set checks
    /// the source's bytes, or the blank where the source has none, each a
    /// file the app reads. A few are held to the tile server's answer too, a
    /// 204 for a blank.
    static func check(
        _ url: URL,
        tiles: [UInt64: SquareArchiveTile],
        against squares: SquareSource,
        located: [LocatedTile],
        filling: [UInt64: [UInt8]],
        server: URL?
    ) async throws {
        let (set, source) = (squares.set, squares.extractor)
        let archive = try PMTilesArchive(contentsOf: url)
        guard archive.header.addressedTiles == UInt64(tiles.count) else {
            fail("\(url.lastPathComponent) addresses \(archive.header.addressedTiles) squares, not \(tiles.count)")
        }
        let byID = Dictionary(located.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let sorted = tiles.sorted { $0.key < $1.key }
        // Every distinct blank once, whatever the sample takes.
        var checkedBlanks: Set<[UInt8]> = []
        let step = set.checkedSquares.map { max(sorted.count / $0, 1) } ?? 1
        // Of the squares read back, every so many is asked of the server too.
        let sampled = (sorted.count + step - 1) / step
        let serverStep = max(sampled / serverCheckedSquares, 1)
        var checked = 0
        var asked = 0
        for (index, (id, tile)) in sorted.enumerated() {
            let square = set.archive.name(of: tile) ?? "\(tile)"
            guard let written = try archive.tile(z: tile.zoom, x: tile.x, y: tile.y) else {
                fail("\(url.lastPathComponent) has no tile for square \(square)")
            }
            let blank = filling[id]
            let isNewBlank = blank.map { checkedBlanks.insert($0).inserted } ?? false
            guard index % step == 0 || isNewBlank else { continue }
            let original: [UInt8]
            if let where_ = byID[id] {
                let raw = try await source.source.read(offset: source.header.tileDataOffset + where_.offset, length: where_.length)
                original = try PMTilesGzip.unpacked(raw, compression: source.header.tileCompression)
            } else if let blank {
                original = blank
            } else {
                fail("\(url.lastPathComponent)'s square \(square) is neither the source's nor blank")
            }
            guard Array(written) == original else { fail("\(url.lastPathComponent) differs at square \(square)") }
            guard set.isReadable(written, tile, byID[id] == nil) else {
                fail("\(url.lastPathComponent)'s square \(square) is no file the app reads")
            }
            checked += 1
            if let server, (checked - 1) % serverStep == 0, asked < serverCheckedSquares {
                let tileURL = server.appending(path: "\(tile.zoom)/\(tile.x)/\(tile.y).\(SquareArchive.tileExtension)")
                switch await servedSquare(tileURL) {
                case .some(.some(let bytes)) where bytes == original: break
                case .some(.none) where byID[id] == nil: break
                case .some: fail("\(tileURL) differs from \(url.lastPathComponent)")
                case .none: fail("\(tileURL) did not answer, asked \(serverAttempts) times")
                }
                asked += 1
            }
        }
        print("  read back \(checked) of \(tiles.count) squares\(server == nil ? "" : ", \(asked) of them against the server")")
    }
}

// MARK: - The commands

extension Tool {
    /// `<set> --manifest <manifest.json> --<set> <archive> --<set>-name
    /// <name> --out <dir>` with the outlines `build` takes: the squares of
    /// every area `manifest` lists, or those `--only` names, cut along the
    /// outline its map was cut along and named for the build it lists them
    /// at, into `<dir>` with a manifest of those areas, each with the file
    /// added in place of any it had. What brings a set to builds already up,
    /// which `upload` then puts beside them.
    static func add(_ set: SquareSet, _ options: Options) async throws {
        guard let source = try await squareSource(of: set, options) else { fail("\(set.name) needs --\(set.name)") }
        let server = options.optional("server").flatMap(URL.init(string:))
        try await addToListed(options, role: set.role) { country, rings, output in
            try await cut(id: country.id, rings: rings, build: country.build, from: source, into: output, server: server)
        }
    }

    /// The archive `--<set>` names, as `--<set>-name` on the tile server,
    /// with `--<set>-margin-km` round each area, or `nil` where no archive is
    /// named.
    static func squareSource(of set: SquareSet, _ options: Options) async throws -> SquareSource? {
        guard let path = options.optional(set.name) else { return nil }
        let margin = options.kilometers("\(set.name)-margin-km", default: set.defaultMarginKilometers)
        let extractor = try await Extractor(source: openSource(path))
        let zoom = set.archive.zoom
        guard Int(extractor.header.minimumZoom) == zoom, Int(extractor.header.maximumZoom) == zoom else {
            fail("\(path) is zooms \(extractor.header.minimumZoom)–\(extractor.header.maximumZoom), not the \(set.name) archive's \(zoom)")
        }
        let name = options.required("\(set.name)-name")
        guard set.archive.isArchiveName(name) else { fail("\(name) is no name of an archive of the \(set.name) set") }
        return SquareSource(
            set: set,
            extractor: extractor,
            name: name,
            marginKilometers: margin,
            metadata: try await extractor.metadata()
        )
    }
}
