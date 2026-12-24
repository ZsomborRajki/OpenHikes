//
//  SheetPoppedDestinationTests.swift
//  OpenHikesTests
//
//  The last build of a screen being popped. `MapSheet` builds every pushed
//  screen in one closure that reads the path, so a pop builds the screen it is
//  taking away once more, after the path has lost its route. That build has to
//  draw what the screen had, and a new push has to start over
//  (``SheetRetained``).
//
//  What each object keeps through a turn of the phone, and what a pop stops,
//  is in ``SheetDestinationStateTests``.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

@Suite("A popped screen's last build")
struct SheetPoppedDestinationTests {
    @Test("a hike's screen and the screens over one are built on what they had as they go")
    func aHikesScreensKeepWhatTheyHadOnTheWayOut() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        // `HikeDetailView`'s `.equatable()` compares its interaction by
        // identity, so a new one would run the screen's body again.
        expectKept(pushing: [.hike(hike)]) { $0.hikeInteraction(for: hike) }

        let adder = SheetRoute.newPlace(hike, HikePlaceSpot(CLLocationCoordinate2D(latitude: 47.6, longitude: 12.9)))
        expectKept(adder, over: [.hike(hike)]) { HikePlaceAdderSession() }

        let place = SheetRoute.place(hike, UUID())
        expectKept(place, over: [.hike(hike)]) { HikePlaceEditSession() }

        let around = SheetRoute.placesAround(hike)
        expectKept(around, over: [.hike(hike)]) { HikePlacesAroundSearch() }

        let nearby = SheetRoute.placesNearby(hike)
        expectKept(nearby, over: [.recording]) { HikePlacesNearbySession() }

        let walk = HikeWalk(
            hikeID: hike.id,
            startedAt: .now,
            endedAt: .now,
            activeSeconds: 600,
            coveredIntervals: [0, 500],
            furthestDistanceMeters: 500,
            routeDistanceMeters: 1000,
            endReason: .ended
        )
        context.insert(walk)
        walk.hike = hike
        let summary = SheetRoute.walk(walk)
        expectKept(summary, over: [.hike(hike)]) { WalkShareSession() }
        expectKept(summary, over: [.hike(hike)]) { PhotoDiscoverySession() }

        let edit = SheetRoute.routeEdit(hike)
        expectKept(edit, over: [.hike(hike)]) { RouteTrimSession() }
    }

    @Test("the shared screens are built on what they had as they go")
    func theSharedScreensKeepWhatTheyHadOnTheWayOut() {
        let listing = CommunityListing.stub()
        expectKept(pushing: [.communityHike(listing)]) { $0.communityPreview(of: listing) }

        let queue = CommunityReviewQueue(transport: nil)
        let submission = CommunityPendingSubmission.stub()
        expectKept(pushing: [.pendingSubmission(submission)]) { $0.review(of: submission, in: queue) }

        let photos = CommunityPendingPhotos.stub()
        expectKept(pushing: [.pendingPhotos(photos)]) { $0.review(of: photos, in: queue) }

        expectKept(.offlineCountries) { OfflineCountriesListState() }
    }

    @Test("what a pop let go of is handed on only until the path changes again")
    func theAsideLastsOneChangeOfPath() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let around = SheetRoute.placesAround(hike)
        let presentation = SheetPresentation()
        presentation.path = [.hike(hike), around]
        func kept() -> HikePlacesAroundSearch { presentation.session(for: around) { HikePlacesAroundSearch() } }
        let search = kept()

        presentation.path = [.hike(hike)]
        #expect(kept() === search)
        presentation.path.append(.place(hike, UUID()))
        #expect(kept() !== search, "nothing is held past the next change")
    }
}

/// As ``expectKept(pushing:poppingTo:sourceLocation:_:)``, for the session
/// `route` keeps, pushed over `path`.
@MainActor
private func expectKept<Session: SheetSession>(
    _ route: SheetRoute,
    over path: [SheetRoute] = [],
    sourceLocation: SourceLocation = #_sourceLocation,
    making make: () -> Session
) {
    expectKept(pushing: path + [route], poppingTo: path, sourceLocation: sourceLocation) { presentation in
        presentation.session(for: route, making: make)
    }
}

/// Pushes `path`, takes what `lookup` hands its screen and pops to `popped`.
/// The builds on the way out have to get that object, and the next push a new
/// one.
@MainActor
private func expectKept<Value: AnyObject>(
    pushing path: [SheetRoute],
    poppingTo popped: [SheetRoute] = [],
    sourceLocation: SourceLocation = #_sourceLocation,
    _ lookup: (SheetPresentation) -> Value
) {
    let presentation = SheetPresentation()
    presentation.path = path
    let shown = lookup(presentation)

    presentation.path = popped
    #expect(lookup(presentation) === shown, "the screen going draws what it had", sourceLocation: sourceLocation)
    #expect(lookup(presentation) === shown, "however often it is built on its way", sourceLocation: sourceLocation)

    presentation.path = path
    let next = lookup(presentation)
    #expect(next !== shown, "pushing it again starts over", sourceLocation: sourceLocation)
    #expect(lookup(presentation) === next, sourceLocation: sourceLocation)
}
