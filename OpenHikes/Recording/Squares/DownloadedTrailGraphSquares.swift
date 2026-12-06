//
//  DownloadedTrailGraphSquares.swift
//  OpenHikes
//
//  The trail graph a downloaded area brought: what lets a recording be
//  matched, a walk warn of its junctions and the trail maker route where the
//  hiker downloaded the map, with no signal.
//
//  Every download of an area for the OpenHikes map takes a file of the
//  routing archive's regions besides its map
//  (``OfflineCountryManifest/Role/routing``): the regions of the area and a
//  few kilometres round it, copied out of the archive the tile server lists,
//  so each is the region a provider would have fetched. A region of that
//  ground with no ways in it is a tile of the file too, holding none, which
//  is what lets the file say *nothing here* as the tile server's 204 does,
//  and lets a region it holds no tile for mean only that the file does not
//  reach it.
//
//  ``TrailGraphSquareLibrary`` reads these before the squares it keeps and
//  before the tile server, region by region, for both of a launch's
//  providers. A protocol rather than ``OfflineCountryArchives`` itself, so a
//  suite hands the library regions of its own, for the reason
//  ``TrailCellFetching`` is one.
//

import Foundation

/// Regions of the trail graph this device holds as part of a download, and
/// keeps for as long as the download.
nonisolated protocol DownloadedTrailGraphSquares: Sendable {
    /// The bytes of the region named `name`
    /// (``RoutingGraphArchive/squareName(for:)``) where a download covers
    /// it: its ``TrailGraphSquareFile``, an empty one included. `nil` for a
    /// region no download covers.
    func trailGraphSquare(named name: String) -> Data?

    /// When the region named `name` came onto this device in a download that
    /// holds it, or `nil` where none does: a region a provider kept from
    /// before then is not the download's, and is read again out of it.
    func trailGraphSquareArrival(named name: String) -> Date?
}

nonisolated extension OfflineCountryArchives: DownloadedTrailGraphSquares {}
