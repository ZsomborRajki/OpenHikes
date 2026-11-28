//
//  HikeProgressCardTests.swift
//  OpenHikesTests
//
//  When the card under a hike's graph is up. It stood under every hike's
//  graph, and for a trail nobody was on it could only repeat where the
//  graph's tracker had been left. It is up now while there is something to
//  follow, and a hiker on another trail is still told which.
//
//  *Follow* is on for a hike until it is turned off, so the switch is not
//  what puts the card up: a fix matched onto the trail is, and so is a walk.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import Testing

@MainActor
@Suite("Hike progress card")
struct HikeProgressCardTests {
    private typealias Parts = HikeProgressCard.Parts

    private static let hike = UUID()
    private static let other = UUID()

    @Test("a trail nobody is on has no card")
    func anIdleTrailHasNoCard() {
        let parts = Parts(isOnTrail: false, hikeID: Self.hike, walkedHikeID: nil)

        #expect(!parts.card)
        #expect(!parts.progress)
    }

    @Test("a trail the hiker is on shows how far along it they are")
    func aTrailTheHikerIsOnShowsItsProgress() {
        let parts = Parts(isOnTrail: true, hikeID: Self.hike, walkedHikeID: nil)

        #expect(parts.card)
        #expect(parts.progress)
    }

    /// A walk between two fixes, or one the hiker has stepped off the line
    /// of, is still a walk.
    @Test("a hiked trail shows its progress, with a fix on it just now or not")
    func aHikedTrailShowsItsProgress() {
        let parts = Parts(isOnTrail: false, hikeID: Self.hike, walkedHikeID: Self.hike)

        #expect(parts.card)
        #expect(parts.progress)
    }

    @Test("while another trail is hiked, the card is up for the line that says so, with no progress of its own")
    func anotherTrailsHikeIsNamed() {
        let parts = Parts(isOnTrail: false, hikeID: Self.hike, walkedHikeID: Self.other)

        #expect(parts.card)
        #expect(!parts.progress)
    }

    /// The card reads this flag and not the match's distance, so a fix that
    /// moves the match along the trail does not draw the card again.
    @Test("the tracker says the hiker is on the trail when a match lands, and not again as it moves")
    func theTrackerSaysWhenTheHikerIsOnTheTrail() async {
        let tracker = TrackerState()
        let here = CLLocationCoordinate2D(latitude: 47.6, longitude: 12.9)
        #expect(!tracker.isOnTrail)

        tracker.showLiveMatch(at: 100, on: here)
        #expect(tracker.isOnTrail)

        let heard = ObservationCounter { _ = tracker.isOnTrail }
        let moved = ObservationCounter { _ = tracker.liveTrackerDistance }
        tracker.showLiveMatch(at: 150, on: here)
        await settleDelegateHop(until: "a read of the match hears it move") { moved.count == 1 }
        #expect(moved.count == 1, "precondition: the match did move")
        #expect(heard.count == 0, "a fix along the trail is not news that the hiker is on it")

        tracker.clearLiveMatch()
        #expect(!tracker.isOnTrail)
    }

    @Test("on this trail while another is hiked, it shows both")
    func onThisTrailBesideAnotherHike() {
        let parts = Parts(isOnTrail: true, hikeID: Self.hike, walkedHikeID: Self.other)

        #expect(parts.card)
        #expect(parts.progress)
    }
}
