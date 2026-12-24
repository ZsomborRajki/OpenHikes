//
//  SquareArchiveServer.swift
//  OpenHikes
//
//  One set of pre-built squares on the OpenHikes tile server: which archive of
//  it to read, and its squares by name. ``SquareArchive`` says what an archive
//  is and where a square is in it.
//
//  **Which archive.** The first in the set's list that this build reads, by the
//  newest manifest there is (``TileServerManifestReader``). Every call has it
//  read if that is due, and waits for the read only where there is no archive
//  to ask yet, or the one asked answers 410.
//
//  **What an answer means.** A tile is the square's file. No tile (204) is
//  ground with nothing on it, because only a build of the whole planet goes up.
//  With no archive this build reads, the library goes on without squares. Any
//  other answer is a square that could not be read, and a call in which every
//  square failed throws.
//
//  **A call has one archive and one deadline.** When the archive is gone, or
//  replaced while it was asked, every square of the call is asked again of the
//  new one: a place that moved between two squares from one build to the next
//  would otherwise be in neither, and an older square is kept for weeks. At the
//  deadline what is still out is cancelled, and what arrived is kept. A
//  cancelled call throws `CancellationError`, whatever arrived.
//

import Foundation
import os

nonisolated final class SquareArchiveServer: TrailCellFetching {
    private static let logger = Logger(subsystem: "OpenHikes", category: "SquareArchives")

    typealias Transport = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

    enum Failure: LogOnlyError, Equatable {
        case status(Int)
        case notHTTP
        /// The call's deadline passed before any of its squares arrived.
        case timedOut
    }

    /// How many of a call's squares are asked for at once.
    static let concurrentRequests = 8

    private enum Answer: Equatable {
        case cell(TrailCellFetch.Cell)
        /// The archive is gone: a 410.
        case retired
    }

    private enum Event {
        case answered(String, Result<Answer, any Error>)
        case expired
    }

    let set: SquareArchive
    let manifests: TileServerManifestReader
    private let mayReadManifest: @Sendable () -> Bool
    /// How long one square's request may go quiet, in seconds.
    let requestTimeout: TimeInterval
    /// How long one call may take in all, in seconds, or `nil` for no limit but
    /// each request's own.
    let callTimeout: TimeInterval?
    private let transport: Transport
    private let clock: @Sendable () -> Date
    private let waitOut: @Sendable (TimeInterval) async -> Void

    /// - Parameters:
    ///   - mayReadManifest: Whether the network may be asked for the manifest. A
    ///     square a hiker's own search asks for always may, in Low Data Mode
    ///     too.
    ///   - waitOut: Returns once the given seconds have passed, or once the task
    ///     waiting is cancelled. A suite passes one it ends itself.
    init(
        set: SquareArchive,
        manifests: TileServerManifestReader,
        mayReadManifest: @escaping @Sendable () -> Bool = { true },
        requestTimeout: TimeInterval,
        callTimeout: TimeInterval? = nil,
        clock: @escaping @Sendable () -> Date = { Date() },
        waitOut: @escaping @Sendable (TimeInterval) async -> Void = { try? await Task.sleep(for: .seconds($0)) },
        transport: @escaping Transport
    ) {
        self.set = set
        self.manifests = manifests
        self.mayReadManifest = mayReadManifest
        self.requestTimeout = requestTimeout
        self.callTimeout = callTimeout
        self.transport = transport
        self.clock = clock
        self.waitOut = waitOut
    }

    var archive: String? { manifests.newest?.archive(of: set) }

    @concurrent
    func fetch(cellsNamed names: [String]) async throws -> TrailCellFetch {
        let deadline = callTimeout.map { clock().addingTimeInterval($0) }
        if archive == nil {
            await manifests.read(unlessReadWithin: TileServerManifestReader.readInterval, mayAsk: mayReadManifest)
        } else {
            manifests.startRead(unlessReadWithin: TileServerManifestReader.readInterval, mayAsk: mayReadManifest)
        }
        try Task.checkCancellation()
        guard let asked = archive else { return TrailCellFetch(manifest: .absent, cells: [:]) }
        var found = try await answers(for: names, in: asked, until: deadline)
        if found.values.contains(.retired) {
            // Retired since the manifest was read.
            await manifests.read(
                unlessReadWithin: TileServerManifestReader.retiredReadInterval,
                mayAsk: mayReadManifest
            )
            try Task.checkCancellation()
        }
        guard let newest = archive else { return TrailCellFetch(manifest: .absent, cells: [:]) }
        if newest != asked {
            found = try await answers(for: names, in: newest, until: deadline)
        }
        guard !found.values.contains(.retired) else { return TrailCellFetch(manifest: .unread, cells: [:]) }
        let cells = found.compactMapValues { answer -> TrailCellFetch.Cell? in
            guard case .cell(let cell) = answer else { return nil }
            return cell
        }
        return TrailCellFetch(manifest: .complete, cells: cells, confirmation: confirmation(of: newest))
    }

    /// Whether `archive` is still the newest once the manifest under way has
    /// been read, or `nil` where it is the newest now. A read that fails leaves
    /// it the newest there is, as it does for the squares asked for next.
    private func confirmation(of archive: String) -> Task<Bool, Never>? {
        let read = manifests.readUnderWay
        guard !isNewest(archive) else { return nil }
        return Task {
            await read?.value
            return self.isNewest(archive)
        }
    }

    /// Whether `archive` is the newest, with no manifest under way that could
    /// name another: asked first, so that one that lands in between counts.
    private func isNewest(_ archive: String) -> Bool {
        manifests.readUnderWay == nil && self.archive == archive
    }

    /// What the server says of each of `names` in `archive`. A square whose
    /// request failed, or that the deadline left unanswered, is
    /// ``TrailCellFetch/Cell/failed``, unless no square arrived at all, which
    /// throws.
    private func answers(
        for names: [String],
        in archive: String,
        until deadline: Date?
    ) async throws -> [String: Answer] {
        var unnamed: [String: Answer] = [:]
        var asked: [(name: String, tile: SquareArchiveTile)] = []
        for name in names {
            if let tile = set.tile(named: name) {
                asked.append((name, tile))
            } else {
                unnamed[name] = .cell(.failed)
            }
        }
        guard !asked.isEmpty else { return unnamed }
        var batch = await ask(asked, in: archive, until: deadline)
        // A call given up on is no answer: read as squares that could not be
        // read, its cancelled ones would send a superseded search on to
        // Overpass.
        try Task.checkCancellation()
        // The deadline came first.
        for (name, _) in asked where batch.answers[name] == nil {
            batch.answers[name] = .cell(.failed)
        }
        if batch.arrived == 0 {
            if batch.expired { throw Failure.timedOut }
            if let first = batch.failures.first { throw first }
        }
        log(batch, of: asked.count)
        return batch.answers.merging(unnamed) { asked, _ in asked }
    }

    private struct Batch {
        var answers: [String: Answer] = [:]
        var failures: [any Error] = []
        var arrived = 0
        var expired = false

        mutating func record(_ event: Event) {
            guard case let .answered(name, result) = event else { return }
            switch result {
            case .success(let answer):
                arrived += 1
                answers[name] = answer
            case .failure(let error):
                failures.append(error)
                answers[name] = .cell(.failed)
            }
        }
    }

    /// `asked`, ``concurrentRequests`` at a time, until `deadline`: then what
    /// is out is cancelled and nothing more is asked.
    private func ask(
        _ asked: [(name: String, tile: SquareArchiveTile)],
        in archive: String,
        until deadline: Date?
    ) async -> Batch {
        var batch = Batch()
        await withTaskGroup(of: Event.self) { group in
            var waiting = asked.makeIterator()
            var outstanding = 0
            func addNext() {
                guard !batch.expired, let (name, tile) = waiting.next() else { return }
                outstanding += 1
                group.addTask {
                    do {
                        return .answered(name, .success(try await self.answer(tile, in: archive)))
                    } catch {
                        return .answered(name, .failure(error))
                    }
                }
            }
            if let deadline {
                let seconds = max(0, deadline.timeIntervalSince(clock()))
                group.addTask {
                    await self.waitOut(seconds)
                    return .expired
                }
            }
            for _ in 0..<Self.concurrentRequests {
                addNext()
            }
            for await event in group {
                if case .expired = event {
                    // Every square answered first, and the wait was ended.
                    guard outstanding > 0 else { continue }
                    batch.expired = true
                    group.cancelAll()
                } else {
                    outstanding -= 1
                    batch.record(event)
                    addNext()
                }
                if outstanding == 0 { group.cancelAll() }
            }
        }
        return batch
    }

    private func log(_ batch: Batch, of count: Int) {
        let list = set.listName
        if batch.expired {
            Self.logger.error(
                "\(count - batch.arrived, privacy: .public) \(list, privacy: .public) squares ran out of time"
            )
        } else if let first = batch.failures.first {
            Self.logger.error(
                """
                \(batch.failures.count, privacy: .public) of \(count, privacy: .public) \(list, privacy: .public) \
                squares failed: \(first.publicLogText, privacy: .public). \(first, privacy: .private)
                """
            )
        }
    }

    private func answer(_ tile: SquareArchiveTile, in archive: String) async throws -> Answer {
        let url = manifests.server.appending(path: SquareArchive.path(of: tile, inArchive: archive))
        var request = URLRequest(url: url, timeoutInterval: requestTimeout)
        request.setValue(TileCache.userAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await transport(request)
        switch response.statusCode {
        // No square the build writes is empty, so an empty 200 is a server or a
        // cache saying there is nothing, as the map reads one.
        case Self.ok where data.isEmpty: return .cell(.absent)
        case Self.ok: return .cell(.found(data))
        case Self.noContent: return .cell(.absent)
        case Self.gone: return .retired
        default: throw Failure.status(response.statusCode)
        }
    }

    private static let ok = 200
    private static let noContent = 204
    private static let gone = 410
}

nonisolated extension SquareArchiveServer {
    /// `set`'s squares on the OpenHikes tile server, in a session of its own
    /// with the library's timeouts. Only a `…ForThisLaunch()` calls this,
    /// behind ``AppLaunchEnvironment/isRunningTests``.
    ///
    /// - Parameters:
    ///   - configuration: The session its requests are made in, for a library
    ///     held to more than the timeouts, or `nil` for
    ///     ``sessionConfiguration(requestTimeout:resourceTimeout:)``'s.
    ///   - manifests: The launch's, but in a suite.
    ///   - mayReadManifest: See the initializer.
    static func live(
        _ set: SquareArchive,
        requestTimeout: TimeInterval,
        resourceTimeout: TimeInterval,
        configuration: URLSessionConfiguration? = nil,
        manifests: TileServerManifestReader = .live,
        mayReadManifest: @escaping @Sendable () -> Bool = { true }
    ) -> SquareArchiveServer {
        let session = configuration
            ?? sessionConfiguration(requestTimeout: requestTimeout, resourceTimeout: resourceTimeout)
        return SquareArchiveServer(
            set: set,
            manifests: manifests,
            mayReadManifest: mayReadManifest,
            requestTimeout: requestTimeout,
            callTimeout: resourceTimeout,
            transport: liveTransport(session)
        )
    }

    /// With no cache: every library keeps the squares it reads itself.
    static func sessionConfiguration(
        requestTimeout: TimeInterval,
        resourceTimeout: TimeInterval
    ) -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = requestTimeout
        configuration.timeoutIntervalForResource = resourceTimeout
        configuration.urlCache = nil
        return configuration
    }

    static func liveTransport(_ configuration: URLSessionConfiguration) -> Transport {
        let session = URLSession(configuration: configuration)
        return { request in
            let (data, answer) = try await session.data(for: request)
            guard let response = answer as? HTTPURLResponse else { throw Failure.notHTTP }
            return (data, response)
        }
    }
}
