//
//  RoutingBuild.swift
//  trail-cells
//
//  The trail maker's graph: every way the trail graph's build files, and the
//  roads that join them (`TrailGraphHighway.all`), filed under every tile of
//  `RoutingGraphArchive.zoom` its box touches, as one PMTiles archive the tile
//  server serves a tile at a time. See `RoutingGraphArchive.swift` for why.
//
//  A planet's roads and trails are billions of nodes, so the ways come in on
//  standard input rather than from a file: `Scripts/trail-cells.sh
//  build-routing` has osmium write them into a pipe a band of longitude at a
//  time, because no index of every node's position fits in memory at once. A
//  way across two bands' edge comes in once from each, and is filed once.
//
//  They are spooled by the trail graph's own squares, four levels up from a
//  tile, a few gigabytes in memory at a time and the rest in a file a square
//  (`Spool`), and each square is then written as its sixteen tiles. A square's
//  tiles are consecutive along the archive's Hilbert curve, so writing the
//  squares in the order of their first tile writes every tile in order, and
//  the archive is clustered. The squares are read back and encoded many at a
//  time; only the writing is in order.
//
//  The archive is written a tile at a time by `TileArchiveWriter`, which
//  `TileArchive.swift` argues.
//
//  **The same extract always gives the same archive**, but for the time it
//  was built, which is in the metadata: a tile's ways are written by id.
//

import Foundation

enum RoutingGraphBuild {
    /// The expressions `osmium tags-filter` is handed, one a line: every way
    /// the graph keeps, and the hiking relations whose names they carry.
    static var osmiumFilters: [String] {
        ["r/route=hiking", "w/highway=\(TrailGraphHighway.all.joined(separator: ","))"]
    }

    /// At most this many squares are read back and encoded at once, and no
    /// more than this many bytes of their spool: the square over Paris is
    /// tens of megabytes spooled and a few hundred decoded.
    static let batchSquares = 64
    static let batchSpoolBytes = 256 << 20

    struct Sizes {
        var count = 0
        var bytes = 0
        var median = 0
        var percentile99 = 0
        var largest: (name: String, bytes: Int, ways: Int)?
    }

    struct Summary {
        var ways = 0
        var nodes = 0
        var notWalkable = 0
        var withoutPositions = 0
        var tiles = Sizes()
        var archiveBytes: UInt64 = 0
        var isClustered = true
        var archive: URL?
    }

    /// Reads the ways from standard input where `options` names them `-`.
    static func run(_ options: BuildOptions) async throws -> Summary {
        let builtAt = Date()
        let set = SquareArchive.routing
        var summary = Summary()
        let names = try TrailGraphSquareBuild.hikingRouteNames(at: options.relationsPath)
        let spoolDirectory = options.outputDirectory.appendingPathExtension("spool")
        let spool = try Spool(directory: spoolDirectory)
        defer { try? FileManager.default.removeItem(at: spoolDirectory) }

        let kept = Set(TrailGraphHighway.all)
        var withPositions = 0
        try OPLFile(path: options.waysPath).forEachLine { line in
            switch try TrailGraphSquareBuild.read(line, keeping: kept, names: names) {
            case .other:
                return
            case .notWalkable:
                summary.notWalkable += 1
            case .withoutPositions:
                summary.withoutPositions += 1
            case .tooShort:
                withPositions += 1
            case .way(let way):
                withPositions += 1
                let record = SpoolRecord.encoded(way)
                for square in TrailGraphSquareGrid.squares(
                    touching: way.nodes,
                    coordinateScale: TrailGraphSquareFile.standardCoordinateScale
                ) {
                    try spool.append(record, to: square)
                }
            }
        }
        if withPositions == 0, summary.withoutPositions > 0 {
            throw BuildError.waysCarryNoPositions(options.waysPath)
        }
        try spool.flush()

        // Asked only now, because the ways can take the best part of an hour to
        // come in, and whatever archive is there by then would be deleted.
        guard try ArchiveOutput.isReplaceable(options.outputDirectory) else {
            throw PackError.outputIsNotAPack(options.outputDirectory.path)
        }
        // An extract that does not say when it was current gives no hour, and
        // `upload-archive` refuses the plain name.
        let name = options.osmTimestamp.map(set.archiveName(forHourOf:)) ?? set.listName
        let output = try ArchiveOutput(replacing: options.outputDirectory, name: name)
        defer { output.discardStaging() }
        let writer = try TileArchiveWriter(url: output.staged, zooms: set.zooms)
        var tileSizes: [(bytes: Int, ways: Int, tile: TrailGraphSquare)] = []
        let reader = spool.reader
        let squares = spool.squares.sorted { firstTileID(of: $0) < firstTileID(of: $1) }
        var batch: [TrailGraphSquare] = []
        var batchBytes = 0
        func writeBatch() async throws {
            for square in try await tiles(of: batch, from: reader) {
                summary.ways += square.ways
                summary.nodes += square.nodes
                for tile in square.tiles {
                    try writer.append(tile.bytes, tileID: tile.id)
                    tileSizes.append((tile.bytes.count, tile.ways, tile.tile))
                }
            }
            batch = []
            batchBytes = 0
        }
        for square in squares {
            batch.append(square)
            batchBytes += reader.bytes(of: square)
            if batch.count >= batchSquares || batchBytes >= batchSpoolBytes { try await writeBatch() }
        }
        if !batch.isEmpty { try await writeBatch() }

        summary.archiveBytes = try writer.finish(metadata: metadata(options))
        summary.isClustered = writer.isClustered
        summary.tiles = sizes(tileSizes.map { ($0.bytes, $0.ways, "z\(RoutingGraphArchive.zoom)/\($0.tile.x)/\($0.tile.y)") })

        summary.archive = try output.replace(with: SquarePack.Record(
            name: name,
            list: set.listName,
            generation: set.generation,
            minimumZoom: set.zooms.lowerBound,
            zoom: set.zoom,
            complete: options.coversTheWorld,
            builtAt: builtAt,
            packedAt: Date(),
            osmTimestamp: options.osmTimestamp,
            squares: summary.tiles.count,
            itemCount: summary.ways,
            bytes: summary.archiveBytes
        ))
        return summary
    }

    /// The id of the first of a square's tiles along the archive's curve.
    static func firstTileID(of square: TrailGraphSquare) -> UInt64 {
        let shift = RoutingGraphArchive.zoom - TrailGraphSquareGrid.squareZoom
        let side = 1 << shift
        var first = UInt64.max
        for row in 0..<side {
            for column in 0..<side {
                first = min(first, PMTilesTileID.id(
                    z: RoutingGraphArchive.zoom,
                    x: (square.x << shift) + column,
                    y: (square.y << shift) + row
                ))
            }
        }
        return first
    }
}

// MARK: - A square's tiles

private extension RoutingGraphBuild {
    struct Tile: Sendable {
        var id: UInt64
        var tile: TrailGraphSquare
        var bytes: Data
        var ways: Int
    }

    struct SquareTiles: Sendable {
        var square: TrailGraphSquare
        var tiles: [Tile]
        /// The ways that start in this square and their nodes, so a way is
        /// counted once however many squares it is filed under.
        var ways: Int
        var nodes: Int
    }

    /// The tiles of every square in `batch`, many at a time, in the batch's
    /// order.
    static func tiles(of batch: [TrailGraphSquare], from reader: SpoolReader) async throws -> [SquareTiles] {
        try await withThrowingTaskGroup(of: (Int, SquareTiles).self) { group in
            for (index, square) in batch.enumerated() {
                group.addTask { (index, try tiles(of: square, from: reader)) }
            }
            var found = [SquareTiles?](repeating: nil, count: batch.count)
            for try await (index, tiles) in group {
                found[index] = tiles
            }
            return found.compactMap(\.self)
        }
    }

    static func tiles(of square: TrailGraphSquare, from reader: SpoolReader) throws -> SquareTiles {
        let scale = TrailGraphSquareFile.standardCoordinateScale
        // By id, and once: a way across two bands' edge was read from each.
        var ways: [TrailGraphSquareFile.Way] = []
        for way in try reader.ways(of: square).sorted(by: { $0.id < $1.id }) where ways.last?.id != way.id {
            ways.append(way)
        }
        let shift = RoutingGraphArchive.zoom - TrailGraphSquareGrid.squareZoom
        var children: [TrailGraphSquare: [TrailGraphSquareFile.Way]] = [:]
        var starting = 0
        var nodes = 0
        for way in ways {
            if let first = way.nodes.first, home(of: first, scale: scale) == square {
                starting += 1
                nodes += way.nodes.count
            }
            for tile in TrailGraphSquareGrid.squares(touching: way.nodes, coordinateScale: scale, zoom: RoutingGraphArchive.zoom)
                where tile.x >> shift == square.x && tile.y >> shift == square.y {
                children[tile, default: []].append(way)
            }
        }
        let tiles = children.map { tile, ways in
            Tile(
                id: PMTilesTileID.id(z: RoutingGraphArchive.zoom, x: tile.x, y: tile.y),
                tile: tile,
                bytes: TrailGraphSquareFile(ways: ways).encoded(),
                ways: ways.count
            )
        }
        return SquareTiles(
            square: square,
            tiles: tiles.sorted { $0.id < $1.id },
            ways: starting,
            nodes: nodes
        )
    }

    /// The square a way's first node is in.
    static func home(of node: TrailGraphSquareFile.Node, scale: Int32) -> TrailGraphSquare {
        let zoom = TrailGraphSquareGrid.squareZoom
        return TrailGraphSquare(
            x: TrailGraphSquareGrid.tileX(Double(node.longitude) / Double(scale), zoom: zoom),
            y: TrailGraphSquareGrid.tileY(Double(node.latitude) / Double(scale), zoom: zoom)
        )
    }
}

// MARK: - What the archive and the summary say

private extension RoutingGraphBuild {
    static func metadata(_ options: BuildOptions) throws -> Data {
        try TileArchiveMetadata(
            name: "OpenHikes routing graph",
            description: "Trails and the roads that join them, one OpenHikes trail graph file a tile "
                + "(OHGS \(TrailGraphSquareFile.formatVersion))",
            attribution: "© OpenStreetMap contributors",
            generation: RoutingGraphArchive.generation,
            complete: options.coversTheWorld,
            osmTimestamp: options.osmTimestamp
        ).encoded()
    }

    static func sizes(_ files: [(bytes: Int, ways: Int, name: String)]) -> Sizes {
        let ordered = files.map(\.bytes).sorted()
        var sizes = Sizes()
        sizes.count = ordered.count
        sizes.bytes = ordered.reduce(0, +)
        guard !ordered.isEmpty else { return sizes }
        sizes.median = ordered[ordered.count / 2]
        sizes.percentile99 = ordered[min(ordered.count - 1, ordered.count * 99 / 100)]
        if let largest = files.max(by: { $0.bytes < $1.bytes }) {
            sizes.largest = (largest.name, largest.bytes, largest.ways)
        }
        return sizes
    }
}
