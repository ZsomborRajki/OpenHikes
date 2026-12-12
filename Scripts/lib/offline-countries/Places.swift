//
//  Places.swift
//  offline-countries
//
//  An area's places: the squares of the places archive (`SquareArchive.places`,
//  one degree square of `PlaceSquareGrid` a tile) that lie within a margin of
//  the area's outline, copied out of the archive the tile server lists, so a
//  place search there (*Search this area*, *Places Around Trail*, *Add Place*,
//  *Places Nearby*) is answered on the device with no signal, and Overpass is
//  never asked.
//
//  **Copied, never rebuilt from an extract of the area.** A square of the
//  planet's build holds every place whose box reaches into it, whole,
//  wherever the rest of it lies; one built from an extract would leave out a
//  campsite whose fence runs over the border, and nothing on screen would say
//  so. So each square here is the square the server sends.
//
//  **Every square the file covers is a tile of it.** The planet's archive has
//  no tile for a square with no places, and the server answers it with a 204,
//  which the app reads as *nothing here* because the archive is the whole
//  world. A file of part of the world cannot say that by leaving a tile out,
//  so each square it covers that the archive has no tile for is written as an
//  empty `PlaceSquareFile`, the same few bytes for every one of them. A square
//  the file has no tile for is one it says nothing about, and the app asks the
//  server for it as it did before there were downloads.
//
//  **The margin is a search's reach past the map.** A search is about the map
//  on screen, which the download draws a few kilometres past the outline, and
//  reaches up to ten kilometres from its middle
//  (`TrailPointQuery.maximumRadiusMeters`), so a search from anywhere on the
//  downloaded map reads only squares of the file.
//
//  **Covered on a finer grid, then as squares.** A square is a degree, and
//  the cover (`SquareCover`) grows a margin by whole squares of the grid it
//  walks, so walked on the places' own grid any margin at all would take in
//  every square round the area, a degree wide: Liechtenstein's one square and
//  the eight round it, rather than the two its margin reaches. So the outline
//  is walked on a grid of a thirty-second of a degree, as the trail graph's
//  is (Routing.swift), and each run of it is then every square it lies in,
//  which reaches past the margin by less than one of those.
//

import Foundation

enum PlaceSquares {
    /// How far round an area's outline its squares reach, in kilometres: the
    /// map's own 3 km and a search's 10 km, and a little over.
    static let defaultMarginKilometers = 15.0

    /// The grid the outline is walked on: squares of a thirty-second of a
    /// degree, whose rows and columns run as `PlaceSquareGrid`'s do, so each
    /// lies in one square of it.
    static let cover = SquareCover(perDegree: 32)

    /// `PlaceSquareGrid`'s own squares, which the file's bounds are of.
    static let grid = SquareCover(perDegree: PlaceSquareGrid.squaresPerDegree)

    /// Every square a square of the cover lies in, where the cover is every
    /// square with its middle inside `rings`, every square an edge of them
    /// passes through, and every square within `marginKilometers` of those.
    /// Row by row from the south, west to east.
    static func squares(rings: [Ring], marginKilometers: Double) -> [PlaceSquare] {
        let step = cover.perDegree / grid.perDegree
        var columnsByRow: [Int: [ClosedRange<Int>]] = [:]
        for (row, runs) in cover.grown(cover.inside(rings), by: marginKilometers) {
            for run in runs {
                columnsByRow[row / step, default: []].append((run.lowerBound / step)...(run.upperBound / step))
            }
        }
        return columnsByRow.keys.sorted().flatMap { row in
            TileCoverage.merged(columnsByRow[row] ?? []).flatMap { run in run.map { PlaceSquare(row: row, column: $0) } }
        }
    }

    /// West, south, east and north of `squares`, in degrees: the whole width
    /// of the world where they wrap round the antimeridian.
    static func bounds(of squares: [PlaceSquare]) -> (west: Double, south: Double, east: Double, north: Double) {
        grid.bounds(of: squares.map { SquareCover.Square(row: $0.row, column: $0.column) })
    }
}

// MARK: - Cutting

/// The places archive an area's squares are copied from.
struct PlacesSource {
    let extractor: Extractor
    /// Its name on the tile server, which its squares are read back from.
    let name: String
    let marginKilometers: Double
    let metadata: [UInt8]
}

extension Tool {
    /// Cuts the squares of `rings` out of `places` into `<id>-places-<build>`,
    /// reads every one back through the app's reader against the source, and
    /// returns the file as the manifest lists it.
    static func cutPlaces(
        id: String,
        rings: [Ring],
        build: String,
        from places: PlacesSource,
        into output: URL,
        server: URL?
    ) async throws -> OfflineCountryManifest.File {
        let source = places.extractor
        guard source.header.tileCompression == PMTilesCompression.uncompressed.rawValue else {
            fail("\(places.name)'s tiles are packed (\(source.header.tileCompression)); an empty square is written as it is")
        }
        let squares = PlaceSquares.squares(rings: rings, marginKilometers: places.marginKilometers)
        guard !squares.isEmpty else { fail("\(id) covers no square of the places") }
        var tiles: [UInt64: PlaceSquare] = [:]
        for square in squares {
            guard let tile = SquareArchive.places.tile(named: PlaceSquareGrid.recordName(for: square)) else {
                fail("square \(square) of \(id) is no tile of the places archive")
            }
            tiles[PMTilesTileID.id(z: tile.zoom, x: tile.x, y: tile.y)] = square
        }
        let ids = tiles.keys.sorted()
        let located = try await source.locate(ids)
        let empty = Array(PlaceSquareFile(places: []).encoded())
        let had = Set(located.map(\.id))
        let filling = Dictionary(uniqueKeysWithValues: ids.filter { !had.contains($0) }.map { ($0, empty) })
        let zoom = SquareArchive.places.zoom
        let bounds = PlaceSquares.bounds(of: squares)
        var header = PMTilesHeader()
        header.minimumZoom = UInt8(zoom)
        header.maximumZoom = UInt8(zoom)
        header.bounds = [bounds.west, bounds.south, bounds.east, bounds.north].map { Int32(($0 * 1e7).rounded()) }
        header.center = [(bounds.west + bounds.east) / 2, (bounds.south + bounds.north) / 2]
            .map { Int32(($0 * 1e7).rounded()) }
        header.centerZoom = UInt8(zoom)
        let name = "\(id)-places-\(build).pmtiles"
        let url = output.appending(path: name)
        let written = try await source.write(
            located,
            filling: filling,
            to: url,
            header: header,
            metadata: labeled(places.metadata, country: id, build: build, source: places.name)
        )
        print("  \(name): \(written.addressed) squares, \(located.count) with places, \(written.bytes) bytes")
        try await checkPlaces(url, squares: tiles, against: source, located: located, empty: empty, server: server.map {
            $0.appending(path: places.name)
        })
        return OfflineCountryManifest.File(
            role: .places,
            path: "countries/\(name)",
            byteCount: Int64(written.bytes),
            sha256: try OfflineCountryDigest.sha256(of: url),
            minimumZoom: zoom,
            maximumZoom: zoom
        )
    }

    /// Reads every square of the written file back through the app's own
    /// reader: each the source's bytes, or the empty square where the source
    /// has none, each a file the app reads, and no tile besides. A few are
    /// held to the tile server's answer too, a 204 for an empty one.
    static func checkPlaces(
        _ url: URL,
        squares: [UInt64: PlaceSquare],
        against source: Extractor,
        located: [LocatedTile],
        empty: [UInt8],
        server: URL?
    ) async throws {
        let archive = try PMTilesArchive(contentsOf: url)
        guard archive.header.addressedTiles == UInt64(squares.count) else {
            fail("\(url.lastPathComponent) addresses \(archive.header.addressedTiles) squares, not \(squares.count)")
        }
        let byID = Dictionary(located.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let step = max(squares.count / serverCheckedSquares, 1)
        var asked = 0
        for (index, (id, square)) in squares.sorted(by: { $0.key < $1.key }).enumerated() {
            guard let tile = SquareArchive.places.tile(named: PlaceSquareGrid.recordName(for: square)),
                  let written = try archive.tile(z: tile.zoom, x: tile.x, y: tile.y)
            else { fail("\(url.lastPathComponent) has no tile for square \(square)") }
            var original = empty
            if let where_ = byID[id] {
                let raw = try await source.source.read(offset: source.header.tileDataOffset + where_.offset, length: where_.length)
                original = try PMTilesGzip.unpacked(raw, compression: source.header.tileCompression)
            }
            guard Array(written) == original else { fail("\(url.lastPathComponent) differs at square \(square)") }
            guard (try? PlaceSquareFile(decoding: written)) != nil else {
                fail("\(url.lastPathComponent)'s square \(square) is no file the app reads")
            }
            if let server, index % step == 0, asked < serverCheckedSquares {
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
        print("  read back \(squares.count) squares\(server == nil ? "" : ", \(asked) of them against the server")")
    }

    /// `places --manifest <manifest.json> --places <archive> --places-name
    /// <name> --out <dir>` with the outlines `build` takes: the places of
    /// every area `manifest` lists, or those `--only` names, cut along the
    /// outline its map was cut along and named for the build it lists them
    /// at, into `<dir>` with a manifest of those areas, each with the file
    /// added in place of any it had. What brings the squares to builds
    /// already up, which `upload` then puts beside them.
    static func places(_ options: Options) async throws {
        guard let source = try await placesSource(options) else { fail("places needs --places") }
        let server = options.optional("server").flatMap(URL.init(string:))
        try await addToListed(options, role: .places) { country, rings, output in
            try await cutPlaces(id: country.id, rings: rings, build: country.build, from: source, into: output, server: server)
        }
    }

    /// The places archive `--places` names, as `--places-name` on the tile
    /// server, with `--places-margin-km` round each area, or `nil` where no
    /// archive is named.
    static func placesSource(_ options: Options) async throws -> PlacesSource? {
        guard let path = options.optional("places") else { return nil }
        let extractor = try await Extractor(source: openSource(path))
        guard Int(extractor.header.minimumZoom) == SquareArchive.places.zoom,
              Int(extractor.header.maximumZoom) == SquareArchive.places.zoom
        else {
            fail("\(path) is zooms \(extractor.header.minimumZoom)–\(extractor.header.maximumZoom), not the places archive's \(SquareArchive.places.zoom)")
        }
        let name = options.required("places-name")
        guard SquareArchive.places.isArchiveName(name) else { fail("\(name) is no name of a places archive") }
        let margin = Double(options.optional("places-margin-km") ?? "") ?? PlaceSquares.defaultMarginKilometers
        return PlacesSource(
            extractor: extractor,
            name: name,
            marginKilometers: margin,
            metadata: try await extractor.metadata()
        )
    }
}
