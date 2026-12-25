//
//  HikePlacesNearbyViewEqualityTests.swift
//  OpenHikesTests
//
//  `MapSheet` builds *Places Nearby* again on every push and pop over it, and
//  on every pass of the sheet, handing it six new closures each time. It is
//  `.equatable()` there so that a copy differing only in those closures is
//  the same screen, and its places are not measured and sorted again (#1706)
//  — see `HikePlacesNearbyView+Equatable.swift`. What is pinned here is the
//  comparison: the closures are left out of it, and what the screen draws
//  from is not.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

@MainActor
@Suite("Places Nearby equality")
struct HikePlacesNearbyViewEqualityTests {
    /// Everything the screen is handed, made once, so that two copies share
    /// all of it but what a case varies.
    private struct Dependencies {
        let container: ModelContainer
        let around = TrailPlacesAround()
        let mapController = MapController()
        let placePins = TrailPlacePinController()
        let photoPins = PhotoMapPinController()
        let session = HikePlacesNearbySession()

        init() throws {
            container = try Fixture.modelContainer()
        }

        func screen(
            of hike: Hike,
            around: TrailPlacesAround? = nil,
            mapController: MapController? = nil,
            placePins: TrailPlacePinController? = nil,
            photoPins: PhotoMapPinController? = nil,
            session: HikePlacesNearbySession? = nil,
            position: @escaping () -> CLLocationCoordinate2D? = { nil }
        ) -> HikePlacesNearbyView {
            HikePlacesNearbyView(
                hike: hike,
                around: around ?? self.around,
                mapController: mapController ?? self.mapController,
                placePins: placePins ?? self.placePins,
                photoPins: photoPins ?? self.photoPins,
                session: session ?? self.session,
                line: { [] },
                position: position,
                hasFix: { false },
                onShowMap: { /* never tapped */ },
                onOpenPhoto: { _ in /* never tapped */ },
                onAddPlace: { _ in /* never pressed */ }
            )
        }
    }

    @Test("a copy that differs only in its closures is the same screen")
    func closuresAreLeftOut() throws {
        let dependencies = try Dependencies()
        let hike = Fixture.hike(in: dependencies.container.mainContext)

        // Two closure literals are two values whatever they do, which is the
        // whole of what made every copy of this screen a different view.
        let first = dependencies.screen(of: hike) { nil }
        let second = dependencies.screen(of: hike) { nil }

        #expect(first == second)
    }

    @Test("another hike, session, map, pins or search is another screen")
    func whatTheScreenDrawsFromIsCompared() throws {
        let dependencies = try Dependencies()
        let context = dependencies.container.mainContext
        let hike = Fixture.hike(in: context)
        let screen = dependencies.screen(of: hike)

        #expect(screen != dependencies.screen(of: Fixture.hike(in: context)))
        #expect(screen != dependencies.screen(of: hike, session: HikePlacesNearbySession()))
        #expect(screen != dependencies.screen(of: hike, mapController: MapController()))
        #expect(screen != dependencies.screen(of: hike, placePins: TrailPlacePinController()))
        #expect(screen != dependencies.screen(of: hike, photoPins: PhotoMapPinController()))
        #expect(screen != dependencies.screen(of: hike, around: TrailPlacesAround()))
    }

    /// The session is compared by identity, so its contents reach the screen
    /// only through what the body reads.
    @Test("another origin to measure the rows from draws the same screen again")
    func theBodyReadsTheOrigin() async throws {
        let dependencies = try Dependencies()
        let screen = dependencies.screen(of: Fixture.hike(in: dependencies.container.mainContext))
        let passes = ObservationCounter { _ = screen.body }

        dependencies.session.origin = CLLocationCoordinate2D(latitude: 47.60, longitude: 12.90)
        await passes.settle()

        #expect(passes.count == 1)
    }

    /// The inputs `==` compares, by name.
    private static let compared: Set = ["hike", "around", "mapController", "placePins", "photoPins", "session"]

    /// A comparison written out by hand is a list somebody has to remember to
    /// extend, and an input it forgets fails quietly: a copy that differs only
    /// there compares equal, and the screen goes on drawing the one it was
    /// first handed. So a new input fails here until `==` has an answer for
    /// it, compared or left out on purpose.
    @Test("every input the screen is handed is compared or left out on purpose")
    func everyInputIsAccountedFor() throws {
        let dependencies = try Dependencies()
        let screen = dependencies.screen(of: Fixture.hike(in: dependencies.container.mainContext))

        // Plain stored properties only: SwiftUI's wrappers are stored as
        // `_name`, and the closures are left out by design.
        let inputs = Set(Mirror(reflecting: screen).children.compactMap { child -> String? in
            guard let label = child.label, !label.hasPrefix("_") else { return nil }
            return String(describing: type(of: child.value)).contains("->") ? nil : label
        })

        #expect(inputs == Self.compared)
    }
}
