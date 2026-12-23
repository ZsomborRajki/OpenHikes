//
//  SheetPoppedDestinationTests.swift
//  OpenHikesTests
//
//  The last build of a screen being popped (#1352).
//
//  `MapSheet` builds every pushed screen in one closure that reads the path,
//  so a pop builds the screen it is taking away once more, after the path has
//  lost its route. Each lookup made a new, empty object there, and the screen
//  slid out reset — a shared hike's preview showing *Loading route…*, *Places
//  Around Trail* with nothing found, *Add Place* back to its kind's name. Every
//  kind of object ``SheetPresentation`` keeps for a screen is held here to the
//  same rule, which ``SheetRetained`` keeps for all of them: that build draws
//  what the screen had, and pushing the route again starts over.
//
//  ``SheetDestinationStateTests`` holds what each object keeps through a turn
//  of the phone, and what a pop stops.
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
        // identity, so a new one there ran the screen's body again, on the
        // first segment and an unread line.
        expectKept(pushing: [.hike(hike)]) { $0.hikeInteraction(for: hike) }

        let adder = SheetRoute.newPlace(hike, HikePlaceSpot(CLLocationCoordinate2D(latitude: 47.6, longitude: 12.9)))
        expectKept(adder, over: [.hike(hike)]) { HikePlaceAdderSession() }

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

        let submission = CommunityPendingSubmission.stub()
        expectKept(pushing: [.pendingSubmission(submission)]) { $0.review(of: submission) }

        let photos = CommunityPendingPhotos.stub()
        expectKept(pushing: [.pendingPhotos(photos)]) { $0.review(of: photos) }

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

/// ``expectKept(pushing:poppingTo:sourceLocation:_:)`` for the session `route`
/// keeps, pushed over `path`.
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

/// Pushes `path`, takes what `lookup` hands its screen, pops to `popped`, and
/// holds the builds on the way out to that object and the next push to a new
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
