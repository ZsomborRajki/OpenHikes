//
//  SquareReader.swift
//  OpenHikes
//
//  How a library reads pre-built squares, whichever set they are of: those a
//  downloaded area brought (``DownloadedSquares``), then those kept from
//  earlier answers, then the server for the rest. What differs between the
//  sets is this value's properties; what an answer makes of a square that is
//  missing is each library's own.
//
//  **A failure is never an empty square.** A square with no tile, in an
//  archive that is the whole world, is ground with nothing on it, and is read
//  and kept as ``empty``. One that would not come, or came and was not a
//  square, is missing from ``Reading/files``, and ``Reading/shortfall`` says
//  why.
//
//  **What arrived is kept**, whatever the rest did, so the next answer asks
//  only for what this one could not read. Only squares out of a set that is
//  the whole world are, and only bytes that decode; a download's squares are
//  the download's to keep, and are never copied.
//

import Algorithms
import Foundation
import os

/// One set's squares, as its library reads them.
nonisolated struct SquareReader<File: Sendable>: Sendable {
    /// Why a square is missing from an answer.
    enum Shortfall: Sendable {
        /// The server lists no archive of the set that this build reads.
        case uncovered
        /// A square did not arrive: the server, or the way to it, failed.
        case unreachable
        /// Every square arrived, and one is not a file this build reads.
        case unreadable
    }

    /// The squares named, as far as they could be read.
    struct Reading: Sendable {
        /// The squares that could be read, by name.
        var files: [String: File] = [:]
        /// Why a square is missing from ``files``, or `nil` when none is
        /// that was asked for.
        var shortfall: Shortfall?
        /// How many of ``files`` a downloaded area brought.
        var downloaded = 0
        /// How many squares were not held, and so to be asked for.
        var asked = 0
        /// How many bytes were kept.
        var keptBytes = 0
        /// How many squares did not arrive, and how many arrived and were
        /// not a file, of an answer the server gave.
        var failed = 0
        var unreadable = 0
    }

    let set: SquareArchive
    let database: any TrailCellFetching
    /// `nil` for a launch with no downloads to read, and for a set no
    /// download has.
    var downloads: (any DownloadedSquares)?
    /// `nil` for a set or a launch that keeps no squares.
    var store: TrailCellStore?
    /// The most squares one request names, for a set asked for in several,
    /// one after another. `nil` for one asked for all at once.
    var maximumPerRequest: Int?
    /// What a square with no tile is read as, and the bytes it is kept as.
    let empty: (file: File, bytes: Data)
    let logger: Logger
    /// Reads a square's bytes, or throws for ones that are not the square.
    let decode: @Sendable (_ name: String, _ bytes: Data) throws -> File
}

nonisolated extension SquareReader {
    /// The squares named `names` that this device holds and can still read.
    /// Reads the disk and asks nobody.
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
                logger.error("Downloaded square \(name, privacy: .public) is not a file this build reads.")
            }
            if let bytes = store?.bytes(ofCellNamed: name), let file = kept(bytes, as: name) {
                reading.files[name] = file
            }
        }
        return reading
    }

    /// The squares named `names`: those held, then the rest from the server.
    ///
    /// A request a square did not arrive for is the last: the network that
    /// failed it would most likely fail the ones after it. A square that
    /// arrived and does not read is that one file's fault, and ends nothing.
    ///
    /// Throws only a cancellation.
    @concurrent
    func read(_ names: [String]) async throws -> Reading {
        var reading = held(names)
        let missing = names.filter { reading.files[$0] == nil }
        reading.asked = missing.count
        for request in missing.chunks(ofCount: maximumPerRequest ?? max(missing.count, 1)) {
            // Asked before every request rather than left to the one that is
            // out, which may finish rather than hear of it.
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

    /// The squares named `names` from the server, in one request, whatever
    /// this device holds. `@concurrent`, so an actor that asks is not held
    /// while a square is decoded.
    ///
    /// Throws only a cancellation: a request given up on is not an
    /// unreachable square.
    @concurrent
    func fetch(_ names: [String]) async throws -> Reading {
        let answer: TrailCellFetch
        do {
            answer = try await database.fetch(cellsNamed: names)
        } catch {
            try Task.checkCancellation()
            logger.error(
                """
                The \(set.rawValue, privacy: .public) squares could not be reached: \
                \(error.localizedDescription, privacy: .public)
                """
            )
            return Reading(shortfall: .unreachable)
        }
        // Asked before any square is looked at, the ones that arrived
        // included, so that every kept square came out of a set that was the
        // whole world.
        return switch answer.manifest {
        case .complete: sort(answer.cells, named: names)
        case .absent: Reading(shortfall: .uncovered)
        case .unread: Reading(shortfall: .unreachable)
        }
    }

    /// The squares named `names` out of `cells`, an answer from a set that is
    /// the whole world, each read before it is kept.
    func sort(_ cells: [String: TrailCellFetch.Cell], named names: [String]) -> Reading {
        var reading = Reading()
        var fresh: [(name: String, bytes: Data)] = []
        for name in names {
            switch cells[name] ?? .failed {
            case .found(let bytes):
                guard let file = try? decode(name, bytes) else {
                    logger.error("Square \(name, privacy: .public) is not a file this build reads.")
                    reading.unreadable += 1
                    continue
                }
                reading.files[name] = file
                fresh.append((name: name, bytes: bytes))

            case .absent:
                reading.files[name] = empty.file
                fresh.append((name: name, bytes: empty.bytes))

            case .failed:
                reading.failed += 1
            }
        }
        store?.save(fresh)
        reading.keptBytes = fresh.reduce(0) { $0 + $1.bytes.count }
        if reading.unreadable > 0 { reading.shortfall = .unreadable }
        if reading.failed > 0 { reading.shortfall = .unreachable }
        return reading
    }

    /// A kept square, or `nil` for one that no longer reads, which is one to
    /// fetch again: the file is only a cache.
    ///
    /// Only here are ``empty``'s bytes the empty square. Sea is kept as no
    /// bytes at all, and no bytes from the server or a download are a square
    /// that failed.
    private func kept(_ bytes: Data, as name: String) -> File? {
        bytes == empty.bytes ? empty.file : try? decode(name, bytes)
    }
}
