//
//  DownloadedPlaceSquares.swift
//  OpenHikes
//
//  The places' squares a downloaded area brought: what lets *Search this
//  area*, *Places Around Trail*, *Add Place* and *Places Nearby* find a
//  place where the hiker has downloaded the map, with no signal.
//
//  Every download of an area for the OpenHikes map takes a file of the
//  places archive's squares besides its map
//  (``OfflineCountryManifest/Role/places``): the squares that reach the area
//  and a margin round it as wide as a place search reaches past the map,
//  copied out of the archive the tile server lists, so each is the square a
//  search would have fetched. A square of that ground with no places in it is
//  a tile of the file too, holding none, which is what lets the file say
//  *nothing here* as the tile server's 204 does, and lets a square it holds no
//  tile for mean only that the file does not reach it.
//
//  ``PlaceSquareLibrary`` reads these before the squares it keeps from the
//  tile server and before the server itself, square by square, so a search
//  inside the margin is answered from the download alone and Overpass is
//  never asked. A protocol rather than ``OfflineCountryArchives`` itself, so a
//  suite hands the library squares of its own, for the reason
//  ``TrailCellFetching`` is one.
//

import Foundation

/// Squares of ``PlaceSquareGrid`` this device holds as part of a download,
/// and keeps for as long as the download.
nonisolated protocol DownloadedPlaceSquares: Sendable {
    /// The bytes of each square of `names` that a download covers, by name:
    /// its ``PlaceSquareFile``, an empty one included. A name missing from
    /// the answer is a square no download covers.
    func placeSquares(named names: [String]) -> [String: Data]
}

nonisolated extension OfflineCountryArchives: DownloadedPlaceSquares {}
