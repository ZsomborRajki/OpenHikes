//
//  PlaceOfTwoKindsTests.swift
//  OpenHikesTests
//
//  A place OpenStreetMap tags as two kinds, a peak that is also a viewpoint,
//  on the two places screens as its kinds are switched off and on.
//
//  Hosted where what is asked, and when, is the screen's. The answers are read
//  off tags, as the squares' and Overpass's are.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import SwiftUI
import Synchronization
import Testing

@MainActor
@Suite("A place of two kinds", .timeLimit(.minutes(2)))
final class PlaceOfTwoKindsTests {
    /// Answers with the peak as the kinds asked for draw it, and remembers
    /// which kinds those were.
    private final class Server: TrailPointSourcing, Sendable {
        private let requests = Mutex<[Set<TrailPlaceSymbol>]>([])

        var asked: [Set<TrailPlaceSymbol>] { requests.withLock { $0 } }

        func places(near _: CommunitySearchArea, showing symbols: Set<TrailPlaceSymbol>) -> [TrailPlace] {
            requests.withLock { $0.append(symbols) }
            return [PlaceOfTwoKindsTests.peak(showing: symbols)].compactMap(\.self)
        }
    }

    /// Answers with the peak as a summit, whatever it is asked for.
    private struct EagerServer: TrailPointSourcing {
        func places(near _: CommunitySearchArea, showing _: Set<TrailPlaceSymbol>) -> [TrailPlace] {
            [PlaceOfTwoKindsTests.peak(showing: [.summit])].compactMap(\.self)
        }
    }

    nonisolated private static let here = CLLocationCoordinate2D(latitude: 47.60, longitude: 12.90)
    private static let line = [
        RouteCoordinate(latitude: 47.60, longitude: 12.90),
        RouteCoordinate(latitude: 47.61, longitude: 12.90),
    ]
    private static let everything = Set(TrailPointQuery.searchableSymbols)
    private static let summitsOff = everything.subtracting([.summit])

    private let container: ModelContainer
    private let hike: Hike
    private let session = HikePlacesNearbySession()
    private let server = Server()
    private let around: TrailPlacesAround

    init() throws {
        container = try Fixture.modelContainer()
        hike = Fixture.hike(in: container.mainContext, route: [])
        try container.mainContext.save()
        around = TrailPlacesAround(finder: TrailPointFinder(source: server))
    }

    nonisolated private static func peak(showing symbols: Set<TrailPlaceSymbol>) -> TrailPlace? {
        TrailPointDecoding.place(
            elementType: "node",
            id: 1,
            latitude: here.latitude,
            longitude: here.longitude,
            tags: ["natural": "peak", "tourism": "viewpoint", "name": "Kopf"],
            showing: symbols
        )
    }

    /// Opens *Places Nearby* and waits for its first search to have landed.
    private func openNearby() async throws -> HostedWindow {
        let window = try HostedWindow(NavigationStack {
            HikePlacesNearbyView(
                hike: self.hike,
                around: self.around,
                mapController: MapController(),
                session: self.session,
                position: { Self.here }
            )
        }
        .modelContainer(container))
        await window.settle(until: "the first search is on the map") {
            self.session.asked.isAnswered && !self.around.candidates.isEmpty
        }
        return window
    }

    private var pins: [TrailPlaceSymbol?] { around.candidates.map(\.place.symbol) }

    // MARK: - Places Nearby

    @Test("Places Nearby keeps a peak as a viewpoint when Summits goes off, and asks nothing")
    func nearbyKeepsThePeakAsAViewpoint() async throws {
        let window = try await openNearby()
        defer { window.dismiss() }
        #expect(pins == [.summit])

        around.finder.filter.setShows(false, .summit)

        await window.settle(until: "the peak is a viewpoint on the map") { self.pins == [.viewpoint] }
        around.finder.filter.setShows(true, .summit)
        await window.settle(until: "and a summit again") { self.pins == [.summit] }
        #expect(server.asked == [Self.everything])
    }

    @Test("Places Nearby keeps a viewpoint that is also a peak when Summits goes on and off again")
    func nearbyKeepsTheViewpoint() async throws {
        around.finder.filter.setShows(false, .summit)
        let window = try await openNearby()
        defer { window.dismiss() }
        #expect(pins == [.viewpoint])

        around.finder.filter.setShows(true, .summit)
        await window.settle(until: "the summits have been asked for") {
            self.server.asked.count == 2 && self.session.asked.isAnswered && self.pins == [.summit]
        }
        around.finder.filter.setShows(false, .summit)

        await window.settle(until: "the peak is a viewpoint on the map") { self.pins == [.viewpoint] }
        #expect(server.asked == [Self.summitsOff, Self.everything])
    }

    @Test("the pin, the card and the saved place are one kind, which stays as it was added")
    func theKindSeenIsTheKindSaved() async throws {
        let window = try await openNearby()
        defer { window.dismiss() }
        let filter = around.finder.filter
        let id = try #require(around.candidates.first?.id)
        let card = {
            HikePlaceAroundCard.Content(
                id: id,
                hike: self.hike,
                line: nil,
                rows: nil,
                search: self.session.search,
                filter: filter
            )
        }
        #expect(card()?.row.place.symbol == .summit)

        filter.setShows(false, .summit)
        await window.settle(until: "the peak is a viewpoint on the map") { self.pins == [.viewpoint] }
        #expect(card()?.row.place.symbol == .viewpoint)

        try session.search.add(id, showing: filter.shown, to: hike, in: container.mainContext)
        filter.setShows(true, .summit)
        await window.settle(until: "the place is no longer on offer") { self.around.candidates.isEmpty }

        #expect(hike.places.map(\.symbol) == [.viewpoint])
        #expect(card()?.isOnHike == true)
        #expect(card()?.row.place.symbol == .viewpoint)
        #expect(server.asked == [Self.everything])
    }

    // MARK: - Places Around Trail

    @Test("Places Around Trail keeps the peak whichever of its kinds is switched on, and asks nothing")
    func aroundKeepsThePeak() async {
        let search = HikePlacesAroundSearch()
        let kinds = { (symbols: Set<TrailPlaceSymbol>) in
            search.candidates(showing: symbols, held: []).map(\.place.symbol)
        }

        await search.search(along: Self.line, from: server, showing: Self.summitsOff).value
        #expect(kinds(Self.summitsOff) == [.viewpoint])
        await search.search(along: Self.line, from: server, showing: Self.everything).value
        #expect(kinds(Self.everything) == [.summit])

        #expect(kinds(Self.summitsOff) == [.viewpoint])
        #expect(!search.needsSearch(showing: Self.summitsOff))
        #expect(kinds(Self.everything.subtracting([.viewpoint])) == [.summit])
        #expect(kinds([.water]).isEmpty)
    }

    // MARK: - A search still out

    @Test("a peak comes in as a viewpoint when Summits goes off while its search is out")
    func aKindSwitchedOffMidSearch() async {
        let finder = around.finder
        var delivered: [TrailPlaceSymbol?] = []
        finder.onFound { delivered = $0.places.map(\.symbol) }

        #expect(finder.search(
            in: CommunitySearchArea(coordinate: Self.here, radiusMeters: 1000),
            along: [],
            avoiding: []
        ))
        // Before the search's task can run: this suite holds the main actor.
        finder.filter.setShows(false, .summit)
        await finder.task?.value

        #expect(delivered == [.viewpoint])
        #expect(finder.notice == nil)
    }

    @Test("a peak answered as a summit is taken as the kind that was asked for")
    func anAnswerOfMoreThanWasAsked() async throws {
        let area = CommunitySearchArea(coordinate: Self.here, radiusMeters: 1000)

        let asViewpoint = try await EagerServer().placesOrKept(near: area, showing: Self.summitsOff)
        let asWater = try await EagerServer().placesOrKept(near: area, showing: [.water])

        #expect(asViewpoint.places.map(\.symbol) == [.viewpoint])
        #expect(asWater.places.isEmpty)
    }

    // MARK: - A place found twice

    private static func kinds(
        after answers: [TrailPlace],
        showing symbols: Set<TrailPlaceSymbol>
    ) -> [TrailPlaceSymbol?] {
        let search = HikePlacesAroundSearch()
        for place in answers { search.receive(TrailPointAnswer(places: [place])) }
        return search.candidates(showing: symbols, held: []).map(\.place.symbol)
    }

    /// A copy kept on the device knows only the kind it was drawn as.
    @Test("a kept copy takes no kind from a place read off its tags", arguments: [true, false])
    func aKeptCopyTakesNoKind(isKeptCopyFirst: Bool) throws {
        let read = try #require(Self.peak(showing: Self.everything))
        var kept = try #require(Self.peak(showing: Self.summitsOff))
        kept.osm?.kinds = []
        let answers = isKeptCopyFirst ? [kept, read] : [read, kept]

        #expect(Self.kinds(after: answers, showing: Self.everything) == [.summit])
        #expect(Self.kinds(after: answers, showing: Self.summitsOff) == [.viewpoint])
        #expect(Self.kinds(after: answers, showing: [.water]).isEmpty)
    }

    @Test("a place whose tags no longer name a kind is not drawn as it")
    func laterTagsReplaceTheKinds() throws {
        let read = try #require(Self.peak(showing: Self.everything))
        var later = try #require(Self.peak(showing: Self.summitsOff))
        later.osm?.kinds = [.viewpoint]

        #expect(Self.kinds(after: [read, later], showing: Self.everything) == [.viewpoint])
        #expect(Self.kinds(after: [read, later], showing: [.summit]).isEmpty)
    }

    // MARK: - What the kinds are read from

    /// A way is asked for as a hut and never as a car park, so it is the one
    /// kind, and the same tags on a node are both.
    @Test("the squares and Overpass name the same kinds, whichever were asked for", arguments: [
        (element: PlaceSquareFile.Element.node, kinds: [TrailPlaceSymbol.shelter, .parking]),
        (element: .way, kinds: [.shelter]),
    ])
    func bothSourcesNameTheSameKinds(element: PlaceSquareFile.Element, kinds: [TrailPlaceSymbol]) throws {
        let hut = PlaceSquareLibraryTests.place(
            element, 1, 47.60, 12.90, ["tourism": "alpine_hut", "amenity": "parking"]
        )
        let square = PlaceSquareFile(places: [hut])
        let answer = Data("""
        {"elements": [{"type": "\(element.name)", "id": 1, "center": {"lat": 47.60, "lon": 12.90}, \
        "tags": {"tourism": "alpine_hut", "amenity": "parking"}}]}
        """.utf8)

        for asked in [Self.everything, [.shelter]] {
            let read = PlaceSquareLibrary.places(in: [square], showing: asked) { _, _ in true }
            let said = try TrailPointDecoding.found(in: answer, showing: asked)
            #expect(read.map(\.osm?.kinds) == [kinds])
            #expect(said.map(\.osm?.kinds) == [kinds])
            #expect(read.map(\.symbol) == [.shelter])
            #expect(said.map(\.symbol) == [.shelter])
        }
    }
}
