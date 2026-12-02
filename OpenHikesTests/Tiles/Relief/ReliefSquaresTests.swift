//
//  ReliefSquaresTests.swift
//  OpenHikesTests
//
//  The heights a map tile's relief is drawn from, read for the tile: what is
//  asked of the tile server and what is not, and what an answer is when a
//  square will not come. The database is the trail squares' stub and the
//  directory is the case's own, for the reason the repository's *Deliberate
//  test seams* section gives.
//

import Foundation
@testable import OpenHikes
import Testing

@Suite("Relief squares")
struct ReliefSquaresTests {
    private static let tile = ReliefFixture.alps
    private static var names: [String] {
        ReliefHeights.squares(under: tile).map(ElevationSquareGrid.recordName(for:)).sorted()
    }

    private static func ground(under tile: VectorTileAddress = tile) -> [ElevationSquare: ElevationSquareFile?] {
        ReliefFixture.squares(under: tile, height: ReliefFixture.hillside)
    }

    private static func heights(of answer: ReliefSquares.Answer) -> ReliefHeights? {
        guard case let .heights(heights) = answer else { return nil }
        return heights
    }

    @Test("a tile's heights are sampled from its squares, each asked for once")
    func heightsAreFetched() async throws {
        let (library, database) = ReliefFixture.library(holding: Self.ground())
        let squares = ReliefSquares(library: library)

        let heights = try #require(Self.heights(of: await squares.heights(under: Self.tile)))

        #expect(heights.tile == Self.tile && heights.side == 256)
        #expect(database.requests.flatMap(\.self).sorted() == Self.names)
    }

    @Test("the tiles of one screen share their squares: each is fetched once, however many tiles ask")
    func tilesShareTheirSquares() async {
        let east = VectorTileAddress(z: Self.tile.z, x: Self.tile.x + 1, y: Self.tile.y)
        let south = VectorTileAddress(z: Self.tile.z, x: Self.tile.x, y: Self.tile.y + 1)
        var ground = Self.ground()
        for other in [east, south] {
            ground.merge(Self.ground(under: other)) { kept, _ in kept }
        }
        let (library, database) = ReliefFixture.library(holding: ground)
        let squares = ReliefSquares(library: library)

        async let first = squares.heights(under: Self.tile)
        async let second = squares.heights(under: east)
        async let third = squares.heights(under: south)
        let answers = await [first, second, third]

        #expect(answers.allSatisfy { Self.heights(of: $0) != nil })
        let asked = database.requests.flatMap(\.self)
        #expect(Set(asked).count == asked.count, "no square was asked for twice")
        #expect(Set(asked) == Set(ground.keys.map(ElevationSquareGrid.recordName(for:))))
    }

    @Test("a tile asked for again is sampled from what is held, and asks nobody")
    func heldSquaresAnswer() async {
        let (library, database) = ReliefFixture.library(holding: Self.ground())
        let squares = ReliefSquares(library: library)
        #expect(squares.heldHeights(under: Self.tile) == nil, "nothing is held before the first answer")

        _ = await squares.heights(under: Self.tile)
        let asked = database.requests.count
        let again = await squares.heights(under: Self.tile)
        let held = squares.heldHeights(under: Self.tile)

        #expect(Self.heights(of: again) != nil && held != nil)
        #expect(database.requests.count == asked)
    }

    @Test("a square fetched for a tile is kept on the device for the next launch")
    func squaresAreKeptOnDisk() async {
        let (library, database) = ReliefFixture.library(holding: Self.ground())
        _ = await ReliefSquares(library: library).heights(under: Self.tile)
        let asked = database.requests.count

        // Another holder over the same library has nothing decoded, and
        // reads what the library kept.
        let later = ReliefSquares(library: library)
        #expect(later.heldHeights(under: Self.tile) != nil)
        #expect(database.requests.count == asked)
    }

    @Test("a square the server has no tile for is sea, and the tile is level")
    func seaIsLevel() async throws {
        let (library, _) = ReliefFixture.library()
        let heights = try #require(Self.heights(of: await ReliefSquares(library: library).heights(under: Self.tile)))
        #expect(heights.heights.allSatisfy { $0 == 0 })
    }

    @Test("one square that will not come leaves the tile with no heights, until it does")
    func oneMissingSquareIsNoAnswer() async {
        let ground = Self.ground()
        let (library, database) = ReliefFixture.library(holding: ground)
        let withheld = ReliefHeights.squares(under: Self.tile)[0]
        database.hold(.failed, as: ElevationSquareGrid.recordName(for: withheld))
        let squares = ReliefSquares(library: library)

        guard case .unavailable = await squares.heights(under: Self.tile) else {
            Issue.record("a tile short of a square has no heights")
            return
        }
        #expect(squares.heldHeights(under: Self.tile) == nil)

        // The server gives it after all: the failure was not kept.
        if case let .some(.some(file)) = ground[withheld] {
            database.hold(.found(file.encoded()), as: ElevationSquareGrid.recordName(for: withheld))
        }
        #expect(Self.heights(of: await squares.heights(under: Self.tile)) != nil)
    }

    @Test("a server that cannot be reached leaves the tile with no heights")
    func unreachableServerIsNoAnswer() async {
        let (library, database) = ReliefFixture.library(holding: Self.ground())
        database.fail(with: URLError(.notConnectedToInternet))

        guard case .unavailable = await ReliefSquares(library: library).heights(under: Self.tile) else {
            Issue.record("no server, no heights")
            return
        }
    }

    @Test("a tile too wide to be shaded is given no relief, and nothing is asked for it")
    func wideTilesAreNotShaded() async {
        let (library, database) = ReliefFixture.library(holding: Self.ground())
        let squares = ReliefSquares(library: library)
        let wide = VectorTileAddress(z: 10, x: 548, y: 357)

        guard case .unshaded = await squares.heights(under: wide) else {
            Issue.record("zoom 10 is drawn without relief")
            return
        }
        #expect(squares.heldHeights(under: wide) == nil)
        #expect(database.requests.isEmpty)
        #expect(!ReliefSquares.shades(wide) && ReliefSquares.shades(Self.tile))
    }

    @Test("only so many squares are held decoded, the ones used longest ago let go first")
    func keepsOnlySoManySquares() async {
        // A row of close tiles a degree apart, which share no squares.
        let tiles = (0..<40).map { VectorTileAddress(z: 16, x: 35_121 + $0 * 182, y: 22_856) }
        var ground: [ElevationSquare: ElevationSquareFile?] = [:]
        for apart in tiles {
            for square in ReliefHeights.squares(under: apart) {
                ground[square] = .some(nil)
            }
        }
        #expect(ground.count > ReliefSquares.keptSquares, "more squares than are held")
        let (library, database) = ReliefFixture.library(holding: ground)
        let squares = ReliefSquares(library: library)
        for apart in tiles {
            _ = await squares.heights(under: apart)
        }
        let asked = database.requests.count

        // The last tile's squares are still decoded; the library kept the
        // first tile's on disk, so neither asks the server again.
        _ = await squares.heights(under: tiles[tiles.count - 1])
        _ = await squares.heights(under: tiles[0])
        #expect(database.requests.count == asked)
    }
}
