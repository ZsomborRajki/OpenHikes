//
//  TrailWidgetTests+Recording.swift
//  OpenWidgetTests
//
//  A live recording outranks the selected trail and takes the whole widget, as on
//  every surface (*The app* in AGENTS.md).
//
//  An extension, so that the parent's `init()` resets the App Group before each
//  test and its trait runs them one at a time, against the one container.
//

import Foundation
import OpenHikesShared
import Testing
import WidgetKit

extension TrailWidgetStoreSuites.TrailWidgetTests {
    @Test("a live recording takes over the widget and deep links back to it")
    func recordingTakesOver() throws {
        defer { try? SharedStore.clearRecording() }
        let trail = Self.snapshot(title: "Selected Trail")
        let recording = Self.recordingSnapshot()
        SharedStore.save(trail)
        try SharedStore.saveRecording(recording)

        let entry = TrailWidgetProvider.currentEntry()

        #expect(entry.recordingSnapshot == recording)
        #expect(entry.snapshot == nil)
        #expect(entry.basemaps == nil)
        let url = try #require(entry.deepLinkURL)
        #expect(
            TrailWidgetDeepLink.destination(from: url) == .recording
        )
    }

    /// A hiker who pauses for lunch is still on the walk, and a widget that went to
    /// the trail and back would flicker. So this turns on the recording existing,
    /// where the reload and the Smart Stack below turn on `isCapturingFixes`.
    @Test("a paused recording keeps the widget rather than handing it back")
    func pausedRecordingKeepsTheWidget() throws {
        defer { try? SharedStore.clearRecording() }
        SharedStore.save(Self.snapshot(title: "Selected Trail"))
        try SharedStore.saveRecording(
            Self.recordingSnapshot(isCapturingFixes: false)
        )

        let entry = TrailWidgetProvider.currentEntry()

        #expect(entry.snapshot == nil, "a pause is not the end of the walk")
        #expect(entry.recordingSnapshot?.isCapturingFixes == false)
        let url = try #require(entry.deepLinkURL)
        #expect(TrailWidgetDeepLink.destination(from: url) == .recording)
    }

    /// The entry drops the trail and the store keeps it. The app goes on writing
    /// the trail's feed through a recording without asking for a redraw
    /// (`TrailWidgetReload`), and counts on finding it here afterwards.
    @Test("the selected trail survives the takeover and returns when the walk ends")
    func selectionReturnsAfterTheRecordingClears() throws {
        let trail = Self.snapshot(title: "Selected Trail")
        SharedStore.save(trail)
        SharedStore.saveBasemapSet(Self.basemapSet(for: trail.hikeID))
        try SharedStore.saveRecording(Self.recordingSnapshot())
        #expect(
            TrailWidgetProvider.currentEntry().snapshot == nil,
            "precondition: the recording has the widget"
        )

        try SharedStore.clearRecording()

        let entry = TrailWidgetProvider.currentEntry()
        #expect(entry.recordingSnapshot == nil)
        #expect(entry.snapshot?.hikeID == trail.hikeID)
        #expect(entry.snapshot?.title == "Selected Trail")
        #expect(entry.basemaps?.hikeID == trail.hikeID, "the rendered map came back with it")
        let url = try #require(entry.deepLinkURL)
        #expect(TrailWidgetDeepLink.destination(from: url) == .hike(trail.hikeID))
    }

    @Test("the widget and the recording control agree on who owns the walk")
    func controlAgreesWithTheWidget() throws {
        defer { try? SharedStore.clearRecording() }
        SharedStore.save(Self.snapshot(title: "Selected Trail"))

        #expect(TrailWidgetProvider.currentEntry().recordingSnapshot == nil)
        #expect(HikeRecordingControlState(snapshot: SharedStore.loadRecording()) == .idle)

        for isCapturingFixes in [true, false] {
            try SharedStore.saveRecording(
                Self.recordingSnapshot(isCapturingFixes: isCapturingFixes)
            )
            #expect(
                TrailWidgetProvider.currentEntry().recordingSnapshot != nil,
                "\(isCapturingFixes)"
            )
            #expect(
                HikeRecordingControlState(snapshot: SharedStore.loadRecording()) == .recording,
                "\(isCapturingFixes)"
            )
        }
    }

    @Test("recordings ask WidgetKit for a sparse gap-filling refresh")
    func recordingUsesShorterRefresh() throws {
        defer { try? SharedStore.clearRecording() }
        try SharedStore.saveRecording(Self.recordingSnapshot())
        let now = Date(timeIntervalSince1970: 1_750_000_000)

        let timeline = TrailWidgetProvider.timeline(from: TrailWidgetProvider.currentEntry(date: now))
        let reload = TrailWidgetProvider.nextReload(
            after: now,
            recording: true
        )

        #expect(timeline.policy == .after(reload))
        #expect(
            reload.timeIntervalSince(now)
                == TrailWidgetProvider.recordingRefreshInterval
        )
    }

    @Test("a paused recording does not spend the location refresh budget")
    func pausedRecordingUsesSafetyNetRefresh() throws {
        defer { try? SharedStore.clearRecording() }
        try SharedStore.saveRecording(
            Self.recordingSnapshot(isCapturingFixes: false)
        )
        let now = Date(timeIntervalSince1970: 1_750_000_000)

        let timeline = TrailWidgetProvider.timeline(from: TrailWidgetProvider.currentEntry(date: now))

        #expect(
            timeline.policy
                == .after(TrailWidgetProvider.nextReload(after: now))
        )
    }

    /// `WidgetRelevance` has no way to read its attributes, so an answer is
    /// told from an empty one by how each prints.
    @Test("the Smart Stack is given a reason only by a recording that is capturing fixes")
    func relevanceFollowsTheRecording() async throws {
        defer { try? SharedStore.clearRecording() }
        let container = try #require(SharedStore.appGroupContainerURL())
        let file = container.appendingPathComponent("recording-snapshot.json")
        SharedStore.save(Self.snapshot(title: "Selected Trail"))
        #expect(await !Self.isPromoted(), "a selected trail alone")

        try SharedStore.saveRecording(Self.recordingSnapshot(isCapturingFixes: false))
        #expect(await !Self.isPromoted(), "a paused recording, which still has the widget")

        try SharedStore.saveRecording(Self.recordingSnapshot())
        #expect(await Self.isPromoted(), "a recording under way")

        var payload = try #require(
            JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any]
        )
        payload["schemaVersion"] = 99
        try JSONSerialization.data(withJSONObject: payload).write(to: file)
        #expect(await !Self.isPromoted(), "a recording of another version")

        try Data("not a recording".utf8).write(to: file)
        #expect(await !Self.isPromoted(), "an unreadable recording")
    }

    private static func isPromoted() async -> Bool {
        let relevance = await TrailWidgetProvider().relevance()
        return String(reflecting: relevance)
            != String(reflecting: WidgetRelevance<TrailWidgetConfiguration>([]))
    }
}
