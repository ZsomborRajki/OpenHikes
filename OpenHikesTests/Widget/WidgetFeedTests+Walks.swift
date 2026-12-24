//
//  WidgetFeedTests+Walks.swift
//  OpenHikesTests
//
//  A walk that starts or ends while the feed has something else under way.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import OpenHikesShared
import SwiftData
import Testing

extension WidgetFeedSuites.WidgetFeedTests {
    /// An import can take the selection with a followed hike's screen still up,
    /// whose next fix can start its walk.
    @Test("a walk that starts while another hike is being published gets its fixes through, and the hike its turn")
    func walkStartsDuringAnotherPublication() async throws {
        let walked = Fixture.hike(in: context, title: "Walked")
        let selected = Fixture.hike(in: context, title: "Selected", route: Fixture.loopRoute)
        try context.save()
        let profile = RouteProfile(route: walked.route)
        tracker.hikeSelectionChanged(to: selected)
        try #require(tracker.isPublishingSelection)

        tracker.walkDidStart(hikeID: walked.id)
        let match = try #require(profile.nearestPoint(to: profile.coordinates[2]))
        tracker.publishLiveFix(hike: walked, profile: profile, match: match)
        await tracker.waitForLiveFixPublish()

        let snapshot = try #require(SharedStore.load())
        #expect(snapshot.hikeID == walked.id)
        #expect(snapshot.liveFix != nil)

        tracker.walkDidEnd(final: nil)
        await tracker.waitForLiveFixPublish()
        await tracker.waitForSelectionPublish()
        #expect(SharedStore.load()?.hikeID == selected.id)
    }

    @Test("a walk on the selected hike leaves that hike's publication to finish")
    func walkStartsDuringItsOwnPublication() async {
        let hike = Fixture.hike(in: context)
        tracker.hikeSelectionChanged(to: hike)

        tracker.walkDidStart(hikeID: hike.id)
        await tracker.waitForSelectionPublish()

        #expect(SharedStore.load()?.hikeID == hike.id)
    }

    @Test("a fix still being matched is dropped once a walk starts on another trail", arguments: [false, true])
    func walkStartsDuringAMatch(onAnotherTrail: Bool) async throws {
        let selected = Fixture.hike(in: context, title: "Selected")
        let walked = Fixture.hike(in: context, title: "Walked", route: Fixture.loopRoute)
        try context.save()
        tracker.hikeSelectionChanged(to: selected)
        await tracker.waitForSelectionPublish()

        let onTheTrail = Fixture.ridgeRoute[3]
        tracker.handleBackgroundFix(CLLocation(latitude: onTheTrail.latitude, longitude: onTheTrail.longitude))
        tracker.walkDidStart(hikeID: onAnotherTrail ? walked.id : selected.id)
        await tracker.waitForLiveFixPublish()

        #expect((SharedStore.load()?.liveFix == nil) == onAnotherTrail)
    }

    @Test("a fix still being written is dropped once a walk starts on another trail")
    func walkStartsBehindAQueuedFix() async throws {
        let selected = Fixture.hike(in: context, title: "Selected")
        let profile = RouteProfile(route: selected.route)
        tracker.hikeSelectionChanged(to: selected)
        await tracker.waitForSelectionPublish()

        let match = try #require(profile.nearestPoint(to: profile.coordinates[2]))
        tracker.publishLiveFix(hike: selected, profile: profile, match: match)
        tracker.walkDidStart(hikeID: Fixture.hike(in: context, title: "Walked", route: Fixture.loopRoute).id)
        await tracker.waitForLiveFixPublish()

        let snapshot = try #require(SharedStore.load())
        #expect(snapshot.liveFix == nil)
    }

    @Test("a selection made right behind a walk's end replaces the one made during it")
    func selectionBehindAWalksEnd() async {
        let walked = Fixture.hike(in: context, title: "Walked")
        let last = Fixture.hike(in: context, title: "Last")
        tracker.hikeSelectionChanged(to: walked)
        tracker.walkDidStart(hikeID: walked.id)
        tracker.hikeSelectionChanged(to: Fixture.hike(in: context, title: "During"))

        tracker.walkDidEnd(final: nil)
        tracker.hikeSelectionChanged(to: last)
        await tracker.waitForLiveFixPublish()
        await tracker.waitForSelectionPublish()

        #expect(tracker.trackedHikeID == last.id)
        #expect(SharedStore.load()?.hikeID == last.id)
    }
}
