//
//  TrailWidgetTests+Pinned.swift
//  OpenWidgetTests
//
//  A widget pinned to a trail of its own.
//
//  An extension, so that the parent's `init()` resets the App Group before each
//  test and its trait runs them one at a time, against the one container.
//

import Foundation
import OpenHikesShared
import Testing
import WidgetKit

extension TrailWidgetStoreSuites.TrailWidgetTests {
    // MARK: Two widgets, two trails

    @Test("a pinned widget draws its own trail while another follows the selection")
    func twoWidgetsShowTwoTrails() {
        let selected = Self.snapshot(hikeID: UUID(), title: "Selected Trail")
        let pinned = Self.snapshot(hikeID: UUID(), title: "Rennsteig")
        SharedStore.save(selected)
        SharedStore.saveTrailSnapshot(pinned)

        let following = TrailWidgetProvider.currentEntry()
        let configured = TrailWidgetProvider.currentEntry(pinnedTo: pinned.hikeID)

        #expect(following.snapshot?.title == "Selected Trail")
        #expect(configured.snapshot?.title == "Rennsteig")
    }

    /// `nil` is what a widget placed before there was a choice decodes as.
    @Test("an unconfigured widget still follows the selection")
    func anUnconfiguredWidgetFollowsTheSelection() {
        let selected = Self.snapshot(title: "Selected Trail")
        SharedStore.save(selected)

        #expect(TrailWidgetProvider.currentEntry(pinnedTo: nil).snapshot?.title == "Selected Trail")
    }

    @Test("a selection change does not move a pinned widget's trail")
    func aSelectionChangeLeavesAPinnedTrailAlone() {
        let pinned = Self.snapshot(hikeID: UUID(), title: "Rennsteig")
        SharedStore.saveTrailSnapshot(pinned)
        SharedStore.save(Self.snapshot(hikeID: UUID(), title: "First Selection"))

        SharedStore.save(Self.snapshot(hikeID: UUID(), title: "Second Selection"))

        #expect(TrailWidgetProvider.currentEntry().snapshot?.title == "Second Selection")
        #expect(
            TrailWidgetProvider.currentEntry(pinnedTo: pinned.hikeID).snapshot?.title
                == "Rennsteig"
        )
    }

    // MARK: A pinned trail with nothing published for it

    @Test("a pinned widget with no snapshot draws nothing rather than the selection")
    func aPinnedWidgetWithNoSnapshotDrawsNothing() {
        SharedStore.save(Self.snapshot(title: "Selected Trail"))

        let entry = TrailWidgetProvider.currentEntry(pinnedTo: UUID())

        #expect(entry.subject == .unloaded)
        #expect(entry.deepLinkURL == nil)
    }

    @Test("a widget following the selection is not pinned, with a trail selected or none")
    func aFollowingWidgetIsNotPinned() {
        #expect(TrailWidgetProvider.currentEntry().subject == .empty)
        let selected = Self.snapshot(title: "Selected Trail")
        SharedStore.save(selected)
        #expect(TrailWidgetProvider.currentEntry().subject == .trail(selected))
    }

    // MARK: A pinned trail nobody is walking

    @Test("a pinned trail with no live fix still draws its route")
    func aPinnedTrailWithoutALiveFixStillDrawsItsRoute() throws {
        let walked = Self.snapshot(
            hikeID: UUID(),
            title: "Selected Trail",
            liveFix: SharedTrailSnapshot.LiveFix(
                coordinate: .init(latitude: 47.6300, longitude: 12.8600),
                distanceAlongRouteMeters: 1200,
                offRouteMeters: 12,
                timestamp: Date(timeIntervalSince1970: 1_700_000_000)
            )
        )
        let pinned = Self.snapshot(hikeID: UUID(), title: "Rennsteig")
        SharedStore.save(walked)
        SharedStore.saveTrailSnapshot(pinned)

        let entry = TrailWidgetProvider.currentEntry(pinnedTo: pinned.hikeID)

        let snapshot = try #require(entry.snapshot)
        #expect(snapshot.liveFix == nil, "only the tracked hike has a live position")
        #expect(!snapshot.polyline.isEmpty, "the static route is what there is to draw")
    }

    // MARK: The rule a pin does not exempt it from

    /// A recording outranks the trail on every surface, and a pinned widget is one.
    @Test("a live recording takes a pinned widget too")
    func aRecordingTakesAPinnedWidgetToo() throws {
        defer { try? SharedStore.clearRecording() }
        let pinned = Self.snapshot(hikeID: UUID(), title: "Rennsteig")
        SharedStore.saveTrailSnapshot(pinned)
        let recording = Self.recordingSnapshot()
        try SharedStore.saveRecording(recording)

        let entry = TrailWidgetProvider.currentEntry(pinnedTo: pinned.hikeID)

        #expect(entry.recordingSnapshot == recording)
        #expect(entry.snapshot == nil, "the takeover is total, pinned or not")
    }

    @Test("a pinned widget's timeline carries its own trail")
    func aPinnedTimelineCarriesItsOwnTrail() {
        SharedStore.save(Self.snapshot(title: "Selected Trail"))
        let pinned = Self.snapshot(hikeID: UUID(), title: "Rennsteig")
        SharedStore.saveTrailSnapshot(pinned)

        let timeline = TrailWidgetProvider.timeline(from: TrailWidgetProvider.currentEntry(pinnedTo: pinned.hikeID))

        #expect(timeline.entries.first?.snapshot?.title == "Rennsteig")
    }
}
