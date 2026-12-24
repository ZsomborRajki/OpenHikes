//
//  TrailCellFetching.swift
//  OpenHikes
//
//  What the tile server is asked about the pre-built squares, and what it means
//  by not having one.
//
//  What the squares cover comes back with them, because a missing square means
//  one of two opposite things. Where the server lists an archive this build
//  reads, it is ground with nothing on it: only a build of the whole planet
//  goes up. Where it lists none, nothing is known about the square.
//
//  The conformance that reaches the server is ``SquareArchiveServer``.
//

import Foundation

/// What one request about some squares came back with.
nonisolated struct TrailCellFetch: Equatable, Sendable {
    /// What the squares' source says they cover.
    nonisolated enum Manifest: Equatable, Sendable {
        /// No squares are published that this build reads.
        case absent
        /// The squares are the whole world, so a missing one is ground with no
        /// routes.
        case complete
        /// Could not be read, which is not the same as there being none.
        case unread
    }

    /// What the source says about one square.
    nonisolated enum Cell: Equatable, Sendable {
        case absent
        case failed
        case found(Data)
    }

    var manifest: Manifest
    /// One entry for each square asked about. A name missing from here is read
    /// as ``Cell/failed``.
    var cells: [String: Cell]
    /// Says whether the squares may be kept on the device, once it is known
    /// whether there is a later build of them. `nil` where there is none, and
    /// they may be kept at once.
    var confirmation: Task<Bool, Never>?
}

/// Where the pre-built squares are fetched from.
nonisolated protocol TrailCellFetching: Sendable {
    /// The squares filed under `names` (``TrailCellGrid/recordName(for:)``) and
    /// what the source says they cover. Throws when the request as a whole
    /// fails; a single square that could not be read is
    /// ``TrailCellFetch/Cell/failed``.
    @concurrent
    func fetch(cellsNamed names: [String]) async throws -> TrailCellFetch
}
