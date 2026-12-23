//
//  RoutingGraphArchive.swift
//  OpenHikes
//
//  The trail graph's archive on the OpenHikes tile server: the zoom and
//  generation it is read at, and what a tile of it is called on the way.
//  ``SquareArchive`` names the archive and says where a tile is asked for.
//
//  Each tile is one of the provider's regions, holding a
//  ``TrailGraphSquareFile`` of every way whose box touches it, whole, and is
//  read by ``TrailGraphSquareLibrary``. Measured on the planet of 2026-11-22,
//  a tile a region is 29% more bytes in all than one filed four levels up, for
//  a quarter of the median download (3.4 KB) and a sixth of the largest (1.7
//  MB, over Paris).
//
//  Compiled by the app and by `Scripts/trail-cells.sh`, so this file imports
//  Foundation and nothing of the app's, and says `nonisolated` on every
//  declaration.
//

import Foundation

nonisolated enum RoutingGraphArchive {
    /// The zoom of the archive's tiles: the provider's regions'.
    static let zoom = TrailGraphSquareGrid.regionZoom

    /// The format of the files its tiles hold, and the generation the tile
    /// server's manifest lists an archive under. This build passes over an
    /// archive of another.
    static let generation = TrailGraphSquareGrid.generation
}

// MARK: - What a tile is called on the way

nonisolated extension RoutingGraphArchive {
    private static var squarePrefix: String { "\(SquareArchive.routing.listName)\(generation)" }
    private static let nameSeparator: Character = "_"
    private static let squareNamePartCount = 4

    /// The name the library asks the server's reader for a tile by:
    /// `routing1_z12_<x>_<y>`.
    static func squareName(for tile: TrailGraphSquare) -> String {
        [squarePrefix, "z\(zoom)", String(tile.x), String(tile.y)].joined(separator: String(nameSeparator))
    }

    /// The tile a name is for, or `nil` for a name that is not one of this
    /// generation's tiles.
    static func tile(named name: String) -> TrailGraphSquare? {
        let parts = name.split(separator: nameSeparator, omittingEmptySubsequences: false)
        let side = TrailGraphSquareGrid.tilesPerSide(atZoom: zoom)
        guard parts.count == squareNamePartCount, parts[0] == squarePrefix, parts[1] == "z\(zoom)",
              let x = Int(parts[2]), let y = Int(parts[3]),
              (0..<side).contains(x), (0..<side).contains(y)
        else { return nil }
        return TrailGraphSquare(x: x, y: y)
    }
}
