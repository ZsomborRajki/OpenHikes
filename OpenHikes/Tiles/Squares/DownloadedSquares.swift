//
//  DownloadedSquares.swift
//  OpenHikes
//
//  The pre-built squares a downloaded area brought: what lets a search, a
//  line's heights and the trail graph be answered with no signal where the
//  hiker has downloaded the map.
//
//  Besides its map, an area's download takes a file for each of four sets of
//  squares (``OfflineCountryManifest/Role``), copied out of the archives the
//  tile server lists, so each square is the one the server would have sent.
//  Every square such a file covers is a tile of it, one with nothing in it
//  included. That lets the file say *nothing here*, as the server's 204
//  does, and leaves a square it holds no tile for meaning only that the file
//  does not reach it.
//
//  So a library reads these square by square, before what it keeps and
//  before the server: ground inside the download asks nothing of the
//  network, and what reaches past it asks for the rest.
//
//  A protocol rather than ``OfflineCountryArchives`` itself, so a suite hands
//  a library squares of its own, for the reason ``TrailCellFetching`` is one.
//

import Foundation

/// Squares this device holds as part of a download, and keeps for as long as
/// the download.
nonisolated protocol DownloadedSquares: Sendable {
    /// The bytes of each square of `set` among `names` that a download
    /// covers, by name, an empty square's included. A name missing from the
    /// answer is a square no download covers.
    func squares(named names: [String], of set: SquareArchive) -> [String: Data]

    /// When the trail graph's region named `name` came onto this device in a
    /// download that holds it, or `nil` where none does: a region a provider
    /// kept from before then is not the download's, and is read again out of
    /// it.
    func trailGraphSquareArrival(named name: String) -> Date?
}

nonisolated extension OfflineCountryArchives: DownloadedSquares {}
