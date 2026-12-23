//
//  DownloadedSquares.swift
//  OpenHikes
//
//  The pre-built squares a downloaded area brought, copied out of the archives
//  the tile server lists. A file covers a square with nothing in it too
//  (``OfflineCountryManifest/Role``), so it can say *nothing here*, as the
//  server's 204 does, and a square it holds no tile for only means that it does
//  not reach it.
//
//  So a library reads these square by square, before what it keeps and before
//  the server. A protocol, so a suite hands a library squares of its own.
//

import Foundation

nonisolated protocol DownloadedSquares: Sendable {
    /// The bytes of each square of `set` among `names` that a download covers,
    /// by name, an empty square's included.
    func squares(named names: [String], of set: SquareArchive) -> [String: Data]

    /// When the trail graph's region named `name` came onto this device in a
    /// download that holds it, or `nil` where none does. A region a provider
    /// kept from before then is read again out of the download.
    func trailGraphSquareArrival(named name: String) -> Date?
}

nonisolated extension OfflineCountryArchives: DownloadedSquares {}
