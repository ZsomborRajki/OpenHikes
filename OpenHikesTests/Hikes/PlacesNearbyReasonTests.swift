//
//  PlacesNearbyReasonTests.swift
//  OpenHikesTests
//
//  Why *Places Nearby* lists nothing is kept with its search, so it is still
//  known when the screen has been built again or the map's caption closed.
//
//  Hosted, because what is asked, and when, is the screen's.
//

import CoreLocation
import Foundation
import MapKit
@testable import OpenHikes
import OpenHikesData
import SwiftData
import SwiftUI
import Synchronization
import Testing

@MainActor
@Suite("Why Places Nearby lists nothing", .timeLimit(.minutes(2)))
final class PlacesNearbyReasonTests {
    /// Answers with what is mapped, or with a refusal while there is one, and
    /// remembers which kinds it was asked for.
    private final class Server: TrailPointSourcing, Sendable {
        private let state: Mutex<(mapped: [TrailPlace], refusal: TrailGraphProviderError?)>
        private let requests = Mutex<[Set<TrailPlaceSymbol>]>([])

        init(mapped: [TrailPlace], refusal: TrailGraphProviderError? = nil) {
            state = Mutex((mapped, refusal))
        }

        var asked: [Set<TrailPlaceSymbol>] { requests.withLock { $0 } }

        func recover() { state.withLock { $0.refusal = nil } }

        func places(near _: CommunitySearchArea, showing symbols: Set<TrailPlaceSymbol>) throws -> [TrailPlace] {
            requests.withLock { $0.append(symbols) }
            let (mapped, refusal) = state.withLock { $0 }
            if let refusal { throw refusal }
            return mapped.filter { $0.symbol.map(symbols.contains) ?? true }
        }
    }

    nonisolated private static let here = CLLocationCoordinate2D(latitude: 47.60, longitude: 12.90)
    private static let spring = place(1, "Spring", .water)
    private static let everything = Set(TrailPointQuery.searchableSymbols)

    private let container: ModelContainer
    private let hike: Hike
    private let session = HikePlacesNearbySession()

    init() throws {
        container = try Fixture.modelContainer()
        hike = Fixture.hike(in: container.mainContext, route: [])
        try container.mainContext.save()
    }

    /// `step` meters or so north of the hiker for each one.
    private static func place(
        _ id: Int64,
        _ name: String,
        _ symbol: TrailPlaceSymbol,
        north step: Int = 1
    ) -> TrailPlace {
        TrailPlace(
            latitude: here.latitude + Double(step) * 0.00001,
            longitude: here.longitude,
            name: name,
            symbol: symbol,
            osm: TrailPlaceOSM(elementType: "node", elementID: id)
        )
    }

    /// The screen as the sheet or the side panel builds it, on the one session
    /// both are handed.
    private func open(_ around: TrailPlacesAround) throws -> HostedWindow {
        try HostedWindow(NavigationStack {
            HikePlacesNearbyView(
                hike: self.hike,
                around: around,
                mapController: MapController(),
                session: self.session,
                position: { Self.here }
            )
        }
        .modelContainer(container))
    }

    /// Opens the screen and waits for its first search to have landed.
    private func opened(asking server: Server) async throws -> (around: TrailPlacesAround, window: HostedWindow) {
        let around = TrailPlacesAround(finder: TrailPointFinder(source: server))
        let window = try open(around)
        await window.settle(until: "the first search has landed") { self.session.asked.isAnswered }
        return (around, window)
    }

    private func names(offeredOn around: TrailPlacesAround) -> [String] { around.candidates.map(\.place.name) }

    @Test("a refusal is still there after the caption is closed and after a turn, until a search answers")
    func aRefusalStaysUntilASearchAnswers() async throws {
        let server = Server(mapped: [Self.spring], refusal: .server(statusCode: 504))
        let (around, upright) = try await opened(asking: server)
        #expect(session.search.phase == .failed(.busy))
        #expect(around.finder.notice == .outage(.busy), "precondition: the map's caption says so too")

        around.finder.dismissNotice()
        #expect(session.search.phase == .failed(.busy))

        upright.dismiss()
        await settleDelegateHop(until: "the screen has let the map go") { !around.isActive }
        let turned = try open(around)
        defer { turned.dismiss() }
        await turned.settle(until: "the screen has the map again") { around.isActive }
        #expect(session.search.phase == .failed(.busy))
        #expect(server.asked.count == 1, "and nothing is asked again unasked")

        server.recover()
        around.finder.regionDidSettle(MKCoordinateRegion(
            center: Self.here,
            latitudinalMeters: PlacesNearbyFrame.minimumSpanMeters,
            longitudinalMeters: PlacesNearbyFrame.minimumSpanMeters
        ))
        around.searchVisibleArea()
        await turned.settle(until: "the answer is on the map") { self.names(offeredOn: around) == ["Spring"] }
        #expect(session.search.phase == .found)
        #expect(session.search.outage == nil)
    }

    @Test("an area with nothing mapped is still known to be empty after the caption is closed and after a turn")
    func anEmptyAreaStaysEmpty() async throws {
        let (around, upright) = try await opened(asking: Server(mapped: []))
        #expect(session.search.phase == .found)

        around.finder.dismissNotice()
        upright.dismiss()
        await settleDelegateHop(until: "the screen has let the map go") { !around.isActive }

        #expect(session.search.phase == .found)
        #expect(session.search.outage == nil)
    }

    /// Forty car parks fill the answer, and the hut is a little further out.
    @Test("switching off the only kind found asks for the others, where the area had more than fit")
    func aKindPastTheLimitIsAskedFor() async throws {
        let carParks = (0..<TrailPointQuery.maximumResults).map { index in
            Self.place(Int64(100 + index), "Car Park", .parking, north: index)
        }
        let hut = Self.place(2, "Hut", .shelter, north: 200)
        let server = Server(mapped: carParks + [hut])
        let (around, window) = try await opened(asking: server)
        defer { window.dismiss() }
        await window.settle(until: "the car parks are on the map") { !around.candidates.isEmpty }
        #expect(!names(offeredOn: around).contains("Hut"), "precondition: the hut did not fit")

        around.finder.filter.setShows(false, .parking)

        await window.settle(until: "the hut is on the map") { self.names(offeredOn: around) == ["Hut"] }
        #expect(server.asked == [Self.everything, Self.everything.subtracting([.parking])])
    }

    @Test("switching off the only kind found asks nothing where the area had no more")
    func aWholeAnswerIsNotAskedAgain() async throws {
        let server = Server(mapped: [Self.spring])
        let (around, window) = try await opened(asking: server)
        defer { window.dismiss() }
        await window.settle(until: "the spring is on the map") { !around.candidates.isEmpty }

        around.finder.filter.setShows(false, .water)

        await window.settle(until: "the spring is off the map") { around.candidates.isEmpty }
        window.render()
        // The last search the finder took, which is still the first.
        await around.finder.task?.value
        #expect(session.search.phase == .found)
        #expect(server.asked.count == 1)
    }

    @Test("a place on the walk before the search is offered once it is removed, with nothing asked")
    func aRemovedPlaceIsOffered() async throws {
        hike.addPlace(Self.spring, in: container.mainContext)
        try container.mainContext.save()
        let server = Server(mapped: [Self.place(1, "Spring", .water)])
        let (around, window) = try await opened(asking: server)
        defer { window.dismiss() }
        #expect(around.finder.notice == .everythingHeld)
        #expect(around.candidates.isEmpty)

        try HikePlaceChange.remove(id: Self.spring.id, from: hike, in: container.mainContext)

        await window.settle(until: "the spring is on the map") { self.names(offeredOn: around) == ["Spring"] }
        #expect(server.asked.count == 1)
    }
}
