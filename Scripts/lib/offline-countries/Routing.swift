//
//  Routing.swift
//  offline-countries
//
//  An area's trail graph: the regions of the routing archive
//  (`SquareArchive.routing`, one z12 tile of `RoutingGraphArchive` a region)
//  that lie within a margin of the area's outline, copied out of the archive
//  the tile server lists, so a line walked, followed or drawn there is
//  matched, warned about at its junctions and routed on the device with no
//  signal.
//
//  **Copied, never rebuilt.** A region of the planet's build holds every way
//  that crosses it, whole, wherever the way runs; one built from an extract
//  of the area would cut a way off at the extract's edge. So each region
//  here is the region the server sends.
//
//  **Every region the file covers is a tile of it.** The world's archive has
//  no tile for a region with no trail or road in it, and the server answers
//  it with a 204, which the app reads as ground with nothing on it because
//  the archive is the whole world. A file of part of the world cannot say
//  that by leaving a tile out, so each region it covers that the archive has
//  no tile for is written as an empty `TrailGraphSquareFile`, the same few
//  bytes for every one of them. A region the file has no tile for is one it
//  says nothing about, and the app asks the server for it as it did before
//  there were downloads.
//
//  **The margin is the heights'**: a line is followed or drawn on the
//  downloaded map, which reaches a few kilometres past the outline, and a
//  region is the unit, so every region within the margin is there whole.
//
//  **Covered on a grid of latitude and longitude, then as regions.** The
//  regions are slippy-map tiles, but the outline is walked on a grid of
//  degrees (`SquareCover`), finer than a region, which grows the margin row
//  by row at each row's own latitude, takes in every square an edge crosses
//  and goes on round the antimeridian. Each run of squares it covers is then
//  every region its box meets. The map's own cover (`TileCoverage`) grows
//  its margin at the area's middle latitude and takes in the tiles of the
//  outline's corners, not of its edges, which a map a few kilometres wider
//  than its outline does not miss and a sliver of ground a region wide would.
//

import Foundation

enum RoutingRegions {
    /// How far round an area's outline its regions reach, in kilometres.
    static let defaultMarginKilometers = 5.0

    /// The grid the outline is walked on: squares of a thirty-second of a
    /// degree, narrower than a region everywhere, so the regions a run of
    /// them meets reach past the margin by less than a square.
    static let cover = SquareCover(perDegree: 32)

    /// The zoom of the archive's tiles: the provider's regions'.
    static var zoom: Int { SquareArchive.routing.zoom }

    /// Every region a square of the cover meets, where the cover is every
    /// square with its middle inside `rings`, every square an edge of them
    /// passes through, and every square within `marginKilometers` of those.
    /// Row by row from the north, west to east.
    static func regions(rings: [Ring], marginKilometers: Double) -> [TrailGraphSquare] {
        let rows = cover.grown(cover.inside(rings), by: marginKilometers)
        let size = 1 << zoom
        let perDegree = Double(cover.perDegree)
        var columnsByRow: [Int: [ClosedRange<Int>]] = [:]
        for (row, runs) in rows {
            let north = tileRow(Double(row + 1) / perDegree - 90, size: size)
            let south = tileRow(Double(row) / perDegree - 90, size: size)
            let top = clamped(Int(north.rounded(.down)), size: size)
            let bottom = clamped(max(Int(south.rounded(.up)) - 1, top), size: size)
            for run in runs {
                let west = tileColumn(Double(run.lowerBound) / perDegree - 180, size: size)
                let east = tileColumn(Double(run.upperBound + 1) / perDegree - 180, size: size)
                let first = clamped(Int(west.rounded(.down)), size: size)
                let last = clamped(max(Int(east.rounded(.up)) - 1, first), size: size)
                for y in top...bottom { columnsByRow[y, default: []].append(first...last) }
            }
        }
        return columnsByRow.keys.sorted().flatMap { y in
            TileCoverage.merged(columnsByRow[y] ?? []).flatMap { run in run.map { TrailGraphSquare(x: $0, y: y) } }
        }
    }

    /// West, south, east and north of `regions`, in degrees: the whole width
    /// of the world where they wrap round the antimeridian.
    static func bounds(of regions: [TrailGraphSquare]) -> (west: Double, south: Double, east: Double, north: Double) {
        let size = 1 << zoom
        let columns = regions.map(\.x)
        let rows = regions.map(\.y)
        let wraps = columns.contains(0) && columns.contains(size - 1)
        let west = wraps ? 0 : columns.min() ?? 0
        let east = wraps ? size : (columns.max() ?? 0) + 1
        return (
            TileCoverage.longitude(ofColumn: west, size: size),
            TileCoverage.latitude(ofRowEdge: (rows.max() ?? 0) + 1, size: size),
            TileCoverage.longitude(ofColumn: east, size: size),
            TileCoverage.latitude(ofRowEdge: rows.min() ?? 0, size: size)
        )
    }

    /// Where `longitude` falls among the columns of a map `size` tiles wide.
    private static func tileColumn(_ longitude: Double, size: Int) -> Double {
        (longitude + 180) / 360 * Double(size)
    }

    /// Where `latitude` falls among the rows, from the north, of a map
    /// `size` tiles tall: past the latitude the map stops at, on its edge.
    private static func tileRow(_ latitude: Double, size: Int) -> Double {
        let limit = TrailGraphSquareGrid.latitudeLimit
        let radians = min(max(latitude, -limit), limit) * .pi / 180
        return (1 - log(tan(radians) + 1 / cos(radians)) / .pi) / 2 * Double(size)
    }

    private static func clamped(_ index: Int, size: Int) -> Int {
        min(max(index, 0), size - 1)
    }
}

// MARK: - Cutting

/// The routing archive an area's regions are copied from.
struct RoutingSource {
    let extractor: Extractor
    /// Its name on the tile server, which its regions are read back from.
    let name: String
    let marginKilometers: Double
    let metadata: [UInt8]
}

extension Tool {
    /// How many of an area's regions are read back against the source, and
    /// how many of those are also asked of the tile server, when one is
    /// named. A sample, as for the heights: a large country is tens of
    /// thousands of regions.
    static let checkedRegions = 400
    static let serverCheckedRegions = 12

    /// Cuts the regions of `rings` out of `routing` into
    /// `<id>-routing-<build>`, reads them back through the app's reader
    /// against the source, and returns the file as the manifest lists it.
    static func cutRouting(
        id: String,
        rings: [Ring],
        build: String,
        from routing: RoutingSource,
        into output: URL,
        server: URL?
    ) async throws -> OfflineCountryManifest.File {
        let source = routing.extractor
        guard source.header.tileCompression == PMTilesCompression.uncompressed.rawValue else {
            fail("\(routing.name)'s tiles are packed (\(source.header.tileCompression)); an empty region is written as it is")
        }
        let regions = RoutingRegions.regions(rings: rings, marginKilometers: routing.marginKilometers)
        guard !regions.isEmpty else { fail("\(id) covers no region of the trail graph") }
        var tiles: [UInt64: TrailGraphSquare] = [:]
        for region in regions {
            guard let tile = SquareArchive.routing.tile(named: RoutingGraphArchive.squareName(for: region)) else {
                fail("region \(region) of \(id) is no tile of the routing archive")
            }
            tiles[PMTilesTileID.id(z: tile.zoom, x: tile.x, y: tile.y)] = region
        }
        let ids = tiles.keys.sorted()
        let located = try await source.locate(ids)
        let empty = Array(TrailGraphSquareFile(ways: []).encoded())
        let had = Set(located.map(\.id))
        let filling = Dictionary(uniqueKeysWithValues: ids.filter { !had.contains($0) }.map { ($0, empty) })
        let zoom = RoutingRegions.zoom
        let bounds = RoutingRegions.bounds(of: regions)
        var header = PMTilesHeader()
        header.minimumZoom = UInt8(zoom)
        header.maximumZoom = UInt8(zoom)
        header.bounds = [bounds.west, bounds.south, bounds.east, bounds.north].map { Int32(($0 * 1e7).rounded()) }
        header.center = [(bounds.west + bounds.east) / 2, (bounds.south + bounds.north) / 2]
            .map { Int32(($0 * 1e7).rounded()) }
        header.centerZoom = UInt8(zoom)
        let name = "\(id)-routing-\(build).pmtiles"
        let url = output.appending(path: name)
        let written = try await source.write(
            located,
            filling: filling,
            to: url,
            header: header,
            metadata: labeled(routing.metadata, country: id, build: build, source: routing.name)
        )
        print("  \(name): \(written.addressed) regions, \(located.count) with ways, \(written.bytes) bytes")
        try await checkRouting(
            url,
            regions: tiles,
            against: source,
            located: located,
            empty: empty,
            server: server.map { $0.appending(path: routing.name) }
        )
        return OfflineCountryManifest.File(
            role: .routing,
            path: "countries/\(name)",
            byteCount: Int64(written.bytes),
            sha256: try OfflineCountryDigest.sha256(of: url),
            minimumZoom: zoom,
            maximumZoom: zoom
        )
    }

    /// Reads the written file back through the app's own reader: a tile for
    /// every region and no other, and for a sample of them the source's
    /// bytes, or the empty region where the source has none, each a file the
    /// app reads. A few are held to the tile server's answer too, a 204 for
    /// an empty one.
    static func checkRouting(
        _ url: URL,
        regions: [UInt64: TrailGraphSquare],
        against source: Extractor,
        located: [LocatedTile],
        empty: [UInt8],
        server: URL?
    ) async throws {
        let archive = try PMTilesArchive(contentsOf: url)
        guard archive.header.addressedTiles == UInt64(regions.count) else {
            fail("\(url.lastPathComponent) addresses \(archive.header.addressedTiles) regions, not \(regions.count)")
        }
        let byID = Dictionary(located.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let sorted = regions.sorted { $0.key < $1.key }
        let step = max(sorted.count / checkedRegions, 1)
        let sampled = (sorted.count + step - 1) / step
        let serverStep = max(sampled / serverCheckedRegions, 1)
        // The empty region once, whatever the sample takes.
        var checkedEmpty = false
        var checked = 0
        var asked = 0
        for (index, (id, region)) in sorted.enumerated() {
            guard let tile = SquareArchive.routing.tile(named: RoutingGraphArchive.squareName(for: region)),
                  let written = try archive.tile(z: tile.zoom, x: tile.x, y: tile.y)
            else { fail("\(url.lastPathComponent) has no tile for region \(region)") }
            let isFirstEmpty = byID[id] == nil && !checkedEmpty
            guard index % step == 0 || isFirstEmpty else { continue }
            var original = empty
            if let where_ = byID[id] {
                let raw = try await source.source.read(offset: source.header.tileDataOffset + where_.offset, length: where_.length)
                original = try PMTilesGzip.unpacked(raw, compression: source.header.tileCompression)
            } else {
                checkedEmpty = true
            }
            guard Array(written) == original else { fail("\(url.lastPathComponent) differs at region \(region)") }
            guard (try? TrailGraphSquareFile(decoding: written)) != nil else {
                fail("\(url.lastPathComponent)'s region \(region) is no file the app reads")
            }
            checked += 1
            if let server, (checked - 1) % serverStep == 0, asked < serverCheckedRegions {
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
        print("  read back \(checked) of \(regions.count) regions\(server == nil ? "" : ", \(asked) of them against the server")")
    }

    /// `routing --manifest <manifest.json> --routing <archive>
    /// --routing-name <name> --out <dir>` with the outlines `build` takes:
    /// the trail graph of every area `manifest` lists, or those `--only`
    /// names, cut along the outline its map was cut along and named for the
    /// build it lists them at, into `<dir>` with a manifest of those areas,
    /// each with the file added in place of any it had. What brings the
    /// regions to builds already up, which `upload` then puts beside them.
    static func routing(_ options: Options) async throws {
        guard let source = try await routingSource(options) else { fail("routing needs --routing") }
        let server = options.optional("server").flatMap(URL.init(string:))
        try await addToListed(options, role: .routing) { country, rings, output in
            try await cutRouting(id: country.id, rings: rings, build: country.build, from: source, into: output, server: server)
        }
    }

    /// The routing archive `--routing` names, as `--routing-name` on the
    /// tile server, with `--routing-margin-km` round each area, or `nil`
    /// where no archive is named.
    static func routingSource(_ options: Options) async throws -> RoutingSource? {
        guard let path = options.optional("routing") else { return nil }
        let extractor = try await Extractor(source: openSource(path))
        guard Int(extractor.header.minimumZoom) == SquareArchive.routing.zoom,
              Int(extractor.header.maximumZoom) == SquareArchive.routing.zoom
        else {
            fail("\(path) is zooms \(extractor.header.minimumZoom)–\(extractor.header.maximumZoom), not the routing archive's \(SquareArchive.routing.zoom)")
        }
        let name = options.required("routing-name")
        guard SquareArchive.routing.isArchiveName(name) else { fail("\(name) is no name of a routing archive") }
        let margin = Double(options.optional("routing-margin-km") ?? "") ?? RoutingRegions.defaultMarginKilometers
        return RoutingSource(
            extractor: extractor,
            name: name,
            marginKilometers: margin,
            metadata: try await extractor.metadata()
        )
    }
}
