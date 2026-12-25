//
//  PlacesNearbyFirstFixTests.swift
//  OpenHikesTests
//
//  *Places Nearby* opened before the walk has a fix: the first one is looked
//  around, once, and leaves a map the hiker has moved since where it is.
//
//  Hosted, because when anything is asked is the screen's.
//

import CoreLocation
import Foundation
import MapKit
@testable import OpenHikes
import OpenHikesData
import RealModule
import SwiftData
import SwiftUI
import Synchronization
import Testing

@MainActor
@Suite("Places Nearby before the first fix", .timeLimit(.minutes(2)))
final class PlacesNearbyFirstFixTests {
    /// The walk as the recorder keeps it, of which only the count is observed.
    @Observable
    final class Walk {
        private var points = 0
        @ObservationIgnored private(set) var here: CLLocationCoordinate2D?
        /// How often the screen has asked ``hasFix()``.
        @ObservationIgnored private(set) var reads = 0

        func hasFix() -> Bool {
            reads += 1
            return points > 0
        }

        func move(to coordinate: CLLocationCoordinate2D) {
            here = coordinate
            points += 1
        }
    }

    @Observable
    final class Phone {
        var phase: ScenePhase = .active
    }

    /// The screen under a phase the suite sets, in place of the window's.
    private struct OnPhone<Content: View>: View {
        let phone: Phone
        @ViewBuilder let content: Content

        var body: some View {
            content.environment(\.scenePhase, phone.phase)
        }
    }

    /// Remembers every area it is asked about, and has a spring in each.
    private final class Server: TrailPointSourcing, Sendable {
        private let asked = Mutex<[CommunitySearchArea]>([])

        var areas: [CommunitySearchArea] { asked.withLock { $0 } }

        func places(near area: CommunitySearchArea, showing _: Set<TrailPlaceSymbol>) -> [TrailPlace] {
            asked.withLock { $0.append(area) }
            return [TrailPlace(coordinate: area.coordinate, name: "Spring", symbol: .water)]
        }
    }

    private static let here = CLLocationCoordinate2D(latitude: 47.60, longitude: 12.90)
    private static let furtherOn = CLLocationCoordinate2D(latitude: 47.61, longitude: 12.90)
    private static let elsewhere = MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 46.40, longitude: 13.80),
        latitudinalMeters: 3000,
        longitudinalMeters: 3000
    )

    private let container: ModelContainer
    private let hike: Hike
    private let walk = Walk()
    private let phone = Phone()
    private let server = Server()
    private let session = HikePlacesNearbySession()
    private let around: TrailPlacesAround
    private let mapController = MapController()
    private let coordinator = MapView.Coordinator()
    private let map = MKMapView(frame: CGRect(origin: .zero, size: HostedWindow.phone))

    init() throws {
        container = try Fixture.modelContainer()
        hike = Fixture.hike(in: container.mainContext, route: [])
        try container.mainContext.save()
        around = TrailPlacesAround(finder: TrailPointFinder(source: server))
        map.setRegion(Self.elsewhere, animated: false)
        coordinator.observeMapController(mapController, on: map)
    }

    /// The area asked about around `coordinate`, with no line to frame.
    private static func surroundings(of coordinate: CLLocationCoordinate2D) throws -> CommunitySearchArea {
        PlacesNearbyFrame.area(of: try #require(PlacesNearbyFrame.region(line: [], position: coordinate)))
    }

    private func isMapCentered(on coordinate: CLLocationCoordinate2D) -> Bool {
        map.region.center.latitude.isApproximatelyEqual(to: coordinate.latitude, absoluteTolerance: 0.05)
    }

    /// The screen as the sheet or the side panel builds it, on the one session
    /// both are handed, once it holds the map.
    private func open() async throws -> HostedWindow {
        let window = try HostedWindow(OnPhone(phone: phone) {
            NavigationStack {
                HikePlacesNearbyView(
                    hike: self.hike,
                    around: self.around,
                    mapController: self.mapController,
                    session: self.session,
                    position: { self.walk.here },
                    hasFix: { self.walk.hasFix() }
                )
            }
        }
        .modelContainer(container))
        await window.settle(until: "the screen has the map") { self.around.isActive }
        return window
    }

    private func close(_ window: HostedWindow) async {
        window.dismiss()
        await settleDelegateHop(until: "the screen has let the map go") { !self.around.isActive }
    }

    /// Taps *Search This Area* over ``elsewhere``, and waits for the answer.
    private func searchElsewhere(in window: HostedWindow) async {
        let asked = server.areas.count
        around.finder.regionDidSettle(Self.elsewhere)
        around.searchVisibleArea()
        await window.settle(until: "the area on the map has answered") {
            self.server.areas.count == asked + 1 && self.session.asked.isAnswered
        }
    }

    @Test("the first fix is framed and asked about, and no fix after it")
    func theFirstFixIsLookedAroundOnce() async throws {
        let window = try await open()
        defer { window.dismiss() }
        #expect(session.movesBeforeFix != nil, "the screen says there is no location yet")
        #expect(server.areas.isEmpty)

        walk.move(to: Self.here)

        await window.settle(until: "the spring is offered") { !self.around.candidates.isEmpty }
        #expect(server.areas == [try Self.surroundings(of: Self.here)])
        #expect(session.origin?.latitude == Self.here.latitude, "the rows are measured from the hiker")
        #expect(session.movesBeforeFix == nil)
        await window.settle(until: "the map is on the hiker") { self.isMapCentered(on: Self.here) }

        let reads = walk.reads
        walk.move(to: Self.furtherOn)
        // A search the next fix had asked for would come ahead of this one.
        await searchElsewhere(in: window)
        #expect(server.areas.count == 2)
        #expect(walk.reads == reads, "neither a body nor the wait reads a later fix")
    }

    @Test("a fix that comes behind the lock screen is looked around once the app is back")
    func aFixInTheBackgroundWaits() async throws {
        let window = try await open()
        defer { window.dismiss() }
        phone.phase = .background
        window.render()

        walk.move(to: Self.here)
        await settleDelegateHop()
        #expect(server.areas.isEmpty)
        #expect(isMapCentered(on: Self.elsewhere.center))

        phone.phase = .active
        await window.settle(until: "the spring is offered") { !self.around.candidates.isEmpty }
        #expect(server.areas == [try Self.surroundings(of: Self.here)])
        await window.settle(until: "the map is on the hiker") { self.isMapCentered(on: Self.here) }
    }

    @Test("a map the hiker has moved since the screen opened stays there, and the list still fills", arguments: [
        false, true,
    ])
    func aMovedMapStays(turning: Bool) async throws {
        var window = try await open()
        defer { window.dismiss() }
        around.hikerDidMoveMap()
        if turning {
            await close(window)
            window = try await open()
        }

        walk.move(to: Self.here)

        await window.settle(until: "the spring is offered") { !self.around.candidates.isEmpty }
        await settleDelegateHop()
        #expect(server.areas == [try Self.surroundings(of: Self.here)])
        #expect(isMapCentered(on: Self.elsewhere.center))
    }

    @Test("Search This Area answers without a fix, and the fix after it asks nothing")
    func searchThisAreaNeedsNoFix() async throws {
        let window = try await open()
        defer { window.dismiss() }

        await searchElsewhere(in: window)
        #expect(session.movesBeforeFix == nil, "nothing is waited for any more")
        walk.move(to: Self.here)
        await searchElsewhere(in: window)

        #expect(server.areas.map(\.coordinate.latitude) == Array(repeating: Self.elsewhere.center.latitude, count: 2))
        #expect(isMapCentered(on: Self.elsewhere.center))
    }

    /// A turn of the phone builds the screen again, and so does Back from *Add
    /// Place*, as far as what is asked goes: the old one has let the map go.
    @Test("a fix that comes while the screen is away is looked around as it comes back, once")
    func aFixWhileAwayIsLookedAroundOnReturn() async throws {
        await close(try await open())
        walk.move(to: Self.here)
        await settleDelegateHop()
        #expect(server.areas.isEmpty, "a screen that is away asks nothing")

        let back = try await open()
        await back.settle(until: "the spring is offered") { !self.around.candidates.isEmpty }
        await back.settle(until: "the map is on the hiker") { self.isMapCentered(on: Self.here) }
        await close(back)
        map.setRegion(Self.elsewhere, animated: false)

        let again = try await open()
        defer { again.dismiss() }
        await searchElsewhere(in: again)
        #expect(server.areas.count == 2, "coming back asks nothing more")
        #expect(isMapCentered(on: Self.elsewhere.center))
    }
}
