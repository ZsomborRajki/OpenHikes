//
//  HikingRouteSquaresTests+Outcomes.swift
//  OpenHikesTests
//
//  What the hiking-routes layer makes of each way a request can end: what it
//  draws and keeps, and how long it leaves alone what did not come.
//

import Foundation
@testable import OpenHikes
import Testing

/// The ways a request for one square brings in nothing.
nonisolated enum RequestForNothing: CaseIterable {
    case brokenSquare
    case cancelled
    case failedSquare
    case noArchive
    case unreachable
    case unreadList

    /// How long the square is left alone.
    var wait: TimeInterval {
        self == .noArchive ? HikingRouteSquares.unavailableRetry : HikingRouteSquares.failedRetry
    }

    /// A server that answers this way about a square it does hold.
    func server(holding square: Data, as name: String) -> StubTrailCellDatabase {
        let cells = [name: TrailCellFetch.Cell.found(square)]
        switch self {
        case .brokenSquare:
            return StubTrailCellDatabase(cells: [name: .found(Data("not a square".utf8))])

        case .cancelled:
            let server = StubTrailCellDatabase(cells: cells)
            server.cancelCallers()
            return server

        case .failedSquare:
            return StubTrailCellDatabase(cells: [name: .failed])

        case .noArchive:
            return StubTrailCellDatabase(manifest: .absent, cells: cells)

        case .unreachable:
            let server = StubTrailCellDatabase(cells: cells)
            server.fail(with: URLError(.notConnectedToInternet))
            return server

        case .unreadList:
            return StubTrailCellDatabase(manifest: .unread, cells: cells)
        }
    }
}

extension HikingRouteSquaresTests {
    @Test(
        "a request that brings in nothing draws and keeps nothing, and waits as long as its reason asks",
        arguments: RequestForNothing.allCases
    )
    func nothingComes(of request: RequestForNothing) async {
        let directory = Self.scratchDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let clock = TestClock()
        let backOff = HeldBackPause()
        let name = Self.name(Self.square)
        let library = HikingRouteSquares(
            server: request.server(holding: Self.file.encoded(), as: name),
            directory: directory,
            clock: clock.read,
            pause: { delay in await backOff.wait(delay) }
        )

        await Self.bringIn([Self.square], from: library)
        await settleDelegateHop(until: "the wait has begun") { backOff.gate.isHolding }

        #expect(backOff.waited == [request.wait])
        #expect(!library.holdsAll([Self.square]))
        backOff.gate.open()

        let nextLaunch = StubTrailCellDatabase()
        await Self.bringIn([Self.square], from: Self.library(nextLaunch, directory: directory, clock: clock.read))
        #expect(nextLaunch.requests == [[name]], "nothing was kept")
    }

    @Test("squares that failed or came broken are asked for again alone, and the others are drawn and kept")
    func onlyWhatDidNotComeIsAskedForAgain() async {
        let directory = Self.scratchDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let clock = TestClock()
        let squares = (0..<4).map { column in
            RouteSquare(level: .detail, row: Self.square.row, column: Self.square.column + column)
        }
        let (found, failed, broken, blank) = (squares[0], squares[1], squares[2], squares[3])
        let file = TrailCellFetch.Cell.found(Self.file.encoded())
        let database = StubTrailCellDatabase(cells: [
            Self.name(found): file,
            Self.name(failed): .failed,
            Self.name(broken): .found(Data("not a square".utf8)),
        ])
        let library = Self.library(database, directory: directory, clock: clock.read)

        await Self.bringIn(squares, from: library)
        #expect(library.drawable([found, blank]).map(\.lines.count) == [1, 0])
        #expect(!library.holdsAll([failed]))
        #expect(!library.holdsAll([broken]))

        database.hold(file, as: Self.name(failed))
        database.hold(file, as: Self.name(broken))
        clock.advance(by: HikingRouteSquares.failedRetry)
        await Self.bringIn(squares, from: library)
        #expect(library.holdsAll(squares))
        #expect(Set(database.requests.last ?? []) == [Self.name(failed), Self.name(broken)])

        // With the network refused, only the disk can bring them in.
        let nextLaunch = Self.library(database, directory: directory, clock: clock.read, allowsFetching: { false })
        await Self.bringIn(squares, from: nextLaunch)
        #expect(nextLaunch.holdsAll(squares), "every square was kept, those of the first request too")
    }
}
