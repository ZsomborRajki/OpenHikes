//
//  TrailCellFetching.swift
//  OpenHikes
//
//  What the tile server is asked about the pre-built squares, and what it
//  means by not having one.
//
//  A search names the squares it needs — see ``TrailCellGrid/cells(reaching:)``
//  — and what the squares cover comes back with them, because a square that
//  is not there means one of two opposite things:
//
//  - the server lists an archive this build reads, and the square is ground
//    with nothing on it. That is an answer, because only a build of the
//    whole planet goes up, so an archive with no tile for a square has
//    nothing to file there;
//  - the server lists none, and nothing is known about the square. That is
//    not an answer, and Overpass is asked as if there were no squares, which
//    is what lets a build of the app ship before its squares do.
//
//  A protocol for the reason ``CuratedTrailSourcing`` is one. The conformance
//  that reaches the server is ``SquareArchiveServer``, and no suite may
//  build it with a live transport — see *A suite must never reach the real
//  transport* in the repository instructions.
//

import Foundation

/// What one request about some squares came back with.
nonisolated struct TrailCellFetch: Equatable, Sendable {
    /// What the squares' source says they cover.
    nonisolated enum Manifest: Equatable, Sendable {
        /// No squares are published that this build reads: none are, or the
        /// first upload of them is still under way.
        case absent
        /// The squares are the whole world, so a square that is not there is
        /// a square with no routes.
        case complete
        /// What the squares cover could not be read, which is not the same as
        /// there being none.
        case unread
    }

    /// What the source says about one square.
    nonisolated enum Cell: Equatable, Sendable {
        /// There is no square under the name.
        case absent
        /// There may be one, and it could not be read.
        case failed
        /// The square's ``TrailCellFile``, as bytes.
        case found(Data)
    }

    var manifest: Manifest
    /// One entry for each square that was asked about. A name missing from
    /// here is read as ``Cell/failed``.
    var cells: [String: Cell]
}

/// Where the pre-built squares are fetched from.
nonisolated protocol TrailCellFetching: Sendable {
    /// The squares filed under `names` — ``TrailCellGrid/recordName(for:)`` —
    /// and what the source says they cover, in one request.
    ///
    /// Throws when the request as a whole fails; a square that could not be
    /// read while others could is ``TrailCellFetch/Cell/failed`` in the
    /// answer.
    @concurrent
    func fetch(cellsNamed names: [String]) async throws -> TrailCellFetch
}
