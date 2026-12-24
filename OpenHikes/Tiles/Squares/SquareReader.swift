//
//  SquareReader.swift
//  OpenHikes
//
//  How a library reads pre-built squares, whichever set they are of: those a
//  downloaded area brought (``DownloadedSquares``), then those kept from
//  earlier answers, then the server for the rest.
//
//  **A failure is never an empty square.** A square with no tile, in an archive
//  that is the whole world, is read as ``empty``. One that would not come, or
//  came and was not a square, is missing from ``Reading/files``, and
//  ``Reading/shortfall`` says why.
//
//  **What arrived is kept**, whatever the rest did, so the next answer asks
//  only for what this one could not read. Only bytes that decode are, and a
//  download's squares never are, because they are the download's to keep.
//

import Algorithms
import Foundation
import os

nonisolated struct SquareReader<File: Sendable>: Sendable {
    /// Why a square is missing from an answer.
    enum Shortfall: Sendable {
        /// The server lists no archive of the set that this build reads.
        case uncovered
        /// The server, or the way to it, failed.
        case unreachable
        /// Every square arrived, and one is not a file this build reads.
        case unreadable
    }

    struct Reading: Sendable {
        var files: [String: File] = [:]
        /// Why a square is missing from ``files``, or `nil` when none is.
        var shortfall: Shortfall?
        /// How many of ``files`` a downloaded area brought.
        var downloaded = 0
        /// How many squares were not held.
        var asked = 0
        /// The bytes of the squares that arrived.
        var bytes = 0
        /// The write that waits for ``TrailCellFetch/confirmation``. No library
        /// waits for it in turn: it is here for a suite.
        var laterWrite: Task<Void, Never>?
        /// How many squares did not arrive, and how many arrived and were not a
        /// file.
        var failed = 0
        var unreadable = 0
    }

    let set: SquareArchive
    let server: any TrailCellFetching
    /// `nil` for a launch with no downloads to read, and for a set no download
    /// has.
    var downloads: (any DownloadedSquares)?
    /// `nil` for a set or a launch that keeps no squares.
    var store: OverpassFileStore<Data>?
    /// The most squares one request names, or `nil` to ask for all at once.
    var maximumPerRequest: Int?
    /// What a square with no tile is read as, and the bytes it is kept as.
    let empty: (file: File, bytes: Data)
    let logger: Logger
    /// Throws for bytes that are not the square.
    let decode: @Sendable (_ name: String, _ bytes: Data) throws -> File
}

nonisolated extension SquareReader {
    /// The squares named `names` that this device holds and can still read,
    /// asking nobody.
    func held(_ names: [String]) -> Reading {
        var reading = Reading()
        let brought = downloads?.squares(named: names, of: set) ?? [:]
        for name in names {
            if let bytes = brought[name] {
                if let file = try? decode(name, bytes) {
                    reading.files[name] = file
                    reading.downloaded += 1
                    continue
                }
                logger.error(
                    """
                    A downloaded \(set.rawValue, privacy: .public) square is not a file this build reads: \
                    \(name, privacy: .private)
                    """
                )
            }
            if let bytes = store?.value(named: name), let file = kept(bytes, as: name) {
                reading.files[name] = file
            }
        }
        return reading
    }

    /// The squares named `names`: those held, then the rest from the server. A
    /// request a square did not arrive for is the last, because the network
    /// would most likely fail the next too. Throws only a cancellation.
    @concurrent
    func read(_ names: [String]) async throws -> Reading {
        var reading = held(names)
        let missing = names.filter { reading.files[$0] == nil }
        reading.asked = missing.count
        for request in missing.chunks(ofCount: maximumPerRequest ?? max(missing.count, 1)) {
            // Asked before every request, because the one that is out may
            // finish rather than hear of it.
            if maximumPerRequest != nil { try Task.checkCancellation() }
            let arrived = try await fetch(Array(request))
            reading.files.merge(arrived.files) { _, fresh in fresh }
            reading.shortfall = arrived.shortfall ?? reading.shortfall
            if arrived.failed + arrived.unreadable > 0 {
                logger.notice(
                    """
                    Of \(request.count, privacy: .public) \(set.rawValue, privacy: .public) squares \
                    \(arrived.failed, privacy: .public) did not arrive and \
                    \(arrived.unreadable, privacy: .public) could not be read; the rest are kept.
                    """
                )
            }
            guard arrived.shortfall == nil || arrived.shortfall == .unreadable else { break }
        }
        return reading
    }

    /// The squares named `names` from the server, in one request, whatever this
    /// device holds. Throws only a cancellation: a request given up on is not an
    /// unreachable square.
    @concurrent
    func fetch(_ names: [String]) async throws -> Reading {
        let answer: TrailCellFetch
        do {
            answer = try await server.fetch(cellsNamed: names)
        } catch {
            try Task.checkCancellation()
            logger.error(
                """
                The \(set.rawValue, privacy: .public) squares could not be reached: \
                \(error.publicLogText, privacy: .public)
                """
            )
            return Reading(shortfall: .unreachable)
        }
        // Asked before any square is looked at, so that every kept square came
        // out of a set that was the whole world.
        switch answer.manifest {
        case .complete:
            return sort(answer, named: names)

        case .absent:
            return Reading(shortfall: .uncovered)

        case .unread:
            logger.error("The archive listed for the \(set.rawValue, privacy: .public) squares could not be read.")
            return Reading(shortfall: .unreachable)
        }
    }

    /// The squares named `names` out of `answer`, from a set that is the whole
    /// world. One with no tile is kept as any other is, or every search beside a
    /// lake would ask for it again.
    private func sort(_ answer: TrailCellFetch, named names: [String]) -> Reading {
        var reading = Reading()
        var fresh: [(name: String, value: Data)] = []
        for name in names {
            switch answer.cells[name] ?? .failed {
            case .found(let bytes):
                guard let file = try? decode(name, bytes) else {
                    logger.error(
                        """
                        A \(set.rawValue, privacy: .public) square is not a file this build reads: \
                        \(name, privacy: .private)
                        """
                    )
                    reading.unreadable += 1
                    continue
                }
                reading.files[name] = file
                fresh.append((name: name, value: bytes))

            case .absent:
                reading.files[name] = empty.file
                fresh.append((name: name, value: empty.bytes))

            case .failed:
                reading.failed += 1
            }
        }
        reading.bytes = fresh.reduce(0) { $0 + $1.value.count }
        if let confirmation = answer.confirmation {
            reading.laterWrite = store.map { store in
                Task { [fresh] in
                    if await confirmation.value { store.save(fresh) }
                }
            }
        } else {
            store?.save(fresh)
        }
        if reading.unreadable > 0 { reading.shortfall = .unreadable }
        if reading.failed > 0 { reading.shortfall = .unreachable }
        return reading
    }

    /// A kept square, or `nil` for one that no longer reads, which is fetched
    /// again. Only here are ``empty``'s bytes the empty square: no bytes at all
    /// from the server or a download are a square that failed.
    private func kept(_ bytes: Data, as name: String) -> File? {
        bytes == empty.bytes ? empty.file : try? decode(name, bytes)
    }
}
