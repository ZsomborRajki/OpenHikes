//
//  TrailCellLibraryTests+Names.swift
//  OpenHikesTests
//
//  What the squares answer a name typed in the map's search field with: the
//  routes in the area called that, best match first, each with its line.
//
//  The other half of each case is what a name search is not. It is no claim
//  about the area, so a square that could not be read leaves out only its own
//  matches rather than the answer; and it is a list of names, so a route by
//  that name outside the area, or in a set that is not the whole world, is not
//  on it.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import Testing

// The coordinates of four routes, which have no better names than their own
// digits.
// swiftlint:disable no_magic_numbers

extension TrailCellLibraryTests {
    // MARK: - Fixtures

    /// The route the feature was asked for by, under its full name: a
    /// Hungarian educational trail whose name carries its ends after it. In
    /// the valley, in the western square.
    private static let sisakvirag = TrailCellFixture.relation(
        4_115_849,
        name: "Sisakvirág tanösvény (Nagykovácsi, Homok-hegy alja – Nagy-Kopasz)",
        from: TrailCellFixture.point(47.625, 12.975),
        to: TrailCellFixture.point(47.63, 12.985)
    )
    /// Another trail of the same kind, whose name holds the word rather than
    /// starting with it. Nearer the valley's middle than any other.
    private static let oregTolgy = TrailCellFixture.relation(
        4_115_846,
        name: "Öreg tölgy erdei tanösvény",
        from: TrailCellFixture.point(47.6201, 12.9701),
        to: TrailCellFixture.point(47.621, 12.972)
    )
    /// A trail whose name starts with the word, further out than both.
    private static let kisHegy = TrailCellFixture.relation(
        77,
        name: "Tanösvény a Kis-hegyen",
        from: TrailCellFixture.point(47.638, 12.94),
        to: TrailCellFixture.point(47.64, 12.945)
    )
    /// A trail of the kind in the valley, filed in the eastern square.
    private static let eastTrail = TrailCellFixture.relation(
        88,
        name: "Keleti tanösvény",
        from: TrailCellFixture.point(47.62, 13.001),
        to: TrailCellFixture.point(47.625, 13.002)
    )

    private func named(
        _ query: String,
        in database: StubTrailCellDatabase,
        limit: Int = CommunityQueryPolicy.resultLimit
    ) async throws -> [CuratedTrail] {
        try await Self.makeLibrary(database).trails(
            named: query,
            in: [Self.valley],
            nearest: Self.valleyCenter,
            limit: limit
        )
    }

    // MARK: - A name

    /// The query is typed without the accent, as a keyboard without one types
    /// it, and is the start of a name that goes on.
    @Test("a name typed in the field is found in the squares of the area, with its line")
    func aNameIsFound() async throws {
        let database = StubTrailCellDatabase(cells: [
            Self.westSquare: TrailCellFixture.found([Self.nearLoop, Self.oregTolgy, Self.sisakvirag]),
        ])

        let trails = try await named("sisakvirag tanosveny", in: database)

        #expect(trails.map(\.relationID) == [Self.sisakvirag.id])
        #expect(trails.first?.name == Self.sisakvirag.tags["name"])
        #expect(trails.first?.route.count == 2, "a route out of a square comes with its line")
        #expect(database.requests == [[Self.westSquare, Self.eastSquare]])
    }

    @Test("a name that starts with what was typed leads, then the nearest of those that hold it")
    func aPrefixLeads() async throws {
        let database = StubTrailCellDatabase(cells: [
            Self.westSquare: TrailCellFixture.found([Self.sisakvirag, Self.oregTolgy, Self.kisHegy]),
        ])

        let trails = try await named("Tanösvény", in: database)
        let first = try await named("Tanösvény", in: database, limit: 1)

        #expect(trails.map(\.relationID) == [Self.kisHegy.id, Self.oregTolgy.id, Self.sisakvirag.id])
        #expect(first.map(\.relationID) == [Self.kisHegy.id], "no more than the limit")
    }

    /// Far Path's square is read for the valley, and the route stands north
    /// of it.
    @Test("a route by that name outside the area is not offered")
    func aNameOutsideTheArea() async throws {
        let database = StubTrailCellDatabase(cells: [
            Self.westSquare: TrailCellFixture.found([Self.nearLoop]),
            Self.eastSquare: TrailCellFixture.found([Self.farPath]),
        ])

        #expect(try await named("far path", in: database).isEmpty)
        #expect(try await named("near loop", in: database).map(\.relationID) == [Self.nearLoop.id])
    }

    // MARK: - What a name search is not

    /// An area search would call this a part and send it to Overpass. A
    /// list of names claims nothing about the routes not on it, so it offers
    /// what the square that was read holds.
    @Test("a square that could not be read leaves out only its own matches")
    func anUnreadSquare() async throws {
        let database = StubTrailCellDatabase(cells: [
            Self.westSquare: TrailCellFixture.found([Self.oregTolgy]),
            Self.eastSquare: .failed,
        ])

        let trails = try await named("tanösvény", in: database)

        #expect(trails.map(\.relationID) == [Self.oregTolgy.id])
    }

    @Test("a square of the area that is read offers its own matches beside the other's")
    func bothSquares() async throws {
        let database = StubTrailCellDatabase(cells: [
            Self.westSquare: TrailCellFixture.found([Self.oregTolgy]),
            Self.eastSquare: TrailCellFixture.found([Self.eastTrail]),
        ])

        let trails = try await named("tanösvény", in: database)

        #expect(Set(trails.map(\.relationID)) == [Self.oregTolgy.id, Self.eastTrail.id])
    }

    /// See ``TrailCellLibrary``'s header: in part of the world a square
    /// cannot say what is missing from it.
    @Test("squares that are not the whole world give no names")
    func notTheWholeWorld() async throws {
        let database = StubTrailCellDatabase(
            manifest: .partial,
            cells: [Self.westSquare: TrailCellFixture.found([Self.oregTolgy])]
        )

        #expect(try await named("tanösvény", in: database).isEmpty)
    }

    @Test("a blank name asks for no square")
    func aBlankName() async throws {
        let database = StubTrailCellDatabase(cells: [
            Self.westSquare: TrailCellFixture.found([Self.oregTolgy]),
        ])

        #expect(try await named(" \n ", in: database).isEmpty)
        #expect(database.requests.isEmpty)
    }
}

// swiftlint:enable no_magic_numbers
