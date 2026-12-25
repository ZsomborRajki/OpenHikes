//
//  TrailWidgetTests.swift
//  OpenWidgetTests
//
//  What the widget makes of what the app wrote. `TimelineProviderContext` has no
//  initializer outside WidgetKit, so the provider is reached through the static
//  functions its own methods call.
//
//  The bundle is hosted by OpenHikes.app for its App Group entitlement, without
//  which there is no container to read.
//

import CoreLocation
import Foundation
import OpenHikesShared
import Testing
import WidgetKit

/// Whether this process can reach the App Group. Without it the suites skip, and
/// `WidgetPreconditionTests` makes that visible.
nonisolated enum WidgetStoreProbe {
    static var isAvailable: Bool {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: SharedStore.appGroupID) != nil
    }

    /// See `SuitePrecondition` in the app's test target.
    static var isStrict: Bool {
        #if REQUIRE_ALL_SUITES
        return true
        #else
        return ProcessInfo.processInfo.environment["OPENHIKES_REQUIRE_ALL_SUITES"] == "1"
        #endif
    }
}

/// Nested, because every suite here writes the one App Group payload. See
/// `TrailWidgetStoreSuites`.
extension TrailWidgetStoreSuites {
@Suite("Trail widget", .serialized)
struct TrailWidgetTests {

    static func snapshot(
        hikeID: UUID = UUID(),
        title: String = "Ridge Loop",
        liveFix: SharedTrailSnapshot.LiveFix? = nil
    ) -> SharedTrailSnapshot {
        SharedTrailSnapshot(
            hikeID: hikeID,
            title: title,
            tintHex: "#34C759FF",
            totalDistanceMeters: 4200,
            polyline: [
                .init(latitude: 47.6300, longitude: 12.8600),
                .init(latitude: 47.6320, longitude: 12.8620),
                .init(latitude: 47.6340, longitude: 12.8600),
            ],
            elevationLowMeters: 600,
            elevationHighMeters: 900,
            elevationGainMeters: 480,
            elevationLossMeters: 460,
            liveFix: liveFix
        )
    }

    static func basemapSet(for hikeID: UUID) -> TrailBasemapSet {
        let rect = UnitMercatorRect(originX: 0.5, originY: 0.3, width: 0.001, height: 0.001)
        return TrailBasemapSet(
            hikeID: hikeID,
            coverage: rect,
            images: [
                TrailBasemap(
                    fileName: "test-\(hikeID.uuidString).png",
                    variant: .square,
                    appearance: .light,
                    pixelWidth: 320,
                    pixelHeight: 320,
                    visibleRect: rect
                ),
            ]
        )
    }

    static func recordingSnapshot(
        sessionID: UUID = UUID(),
        isCapturingFixes: Bool = true
    ) -> SharedRecordingSnapshot {
        SharedRecordingSnapshot(
            sessionID: sessionID,
            startedAt: Date(timeIntervalSince1970: 1_750_000_000),
            distanceMeters: 1200,
            pointCount: 240,
            polyline: [
                .init(latitude: 47.6300, longitude: 12.8600),
                .init(latitude: 47.6320, longitude: 12.8620),
            ],
            isCapturingFixes: isCapturingFixes
        )
    }

    init() {
        SharedStore.clear()
        // Not part of `clear()`: deselection spares a pinned trail's map.
        SharedStore.clearBasemaps()
        try? SharedStore.clearRecording()
        // A reading the weather suite left could add an entry to the timelines
        // counted here.
        SharedStore.clearWeatherReading()
    }

    // MARK: The timeline

    @Test("the timeline is one entry and a distant self-healing reload")
    func timelineIsOneEntryAndASafetyNet() throws {
        let stored = Self.snapshot()
        SharedStore.save(stored)

        let now = Date(timeIntervalSince1970: 1_750_000_000)
        let timeline = TrailWidgetProvider.timeline(from: TrailWidgetProvider.currentEntry(date: now))

        #expect(timeline.entries.count == 1, "there is nothing to predict — the app pushes updates")
        let entry = try #require(timeline.entries.first)
        #expect(entry.date == now)
        #expect(entry.snapshot?.hikeID == stored.hikeID)

        // `TimelineReloadPolicy` is opaque, so it is compared with the one the
        // widget says it schedules.
        let reload = TrailWidgetProvider.nextReload(after: now)
        #expect(timeline.policy == .after(reload), "a missed push would otherwise be permanent")
        #expect(
            reload.timeIntervalSince(now) >= 5 * 3600,
            "a near reload would spend the daily budget the pushes need"
        )
    }

    @Test("the timeline's entry carries the trail the app last wrote")
    func timelineReflectsTheStoredTrail() {
        let first = Self.snapshot(title: "First")
        SharedStore.save(first)
        #expect(TrailWidgetProvider.currentEntry().snapshot?.title == "First")

        let second = Self.snapshot(title: "Second")
        SharedStore.save(second)

        let entry = TrailWidgetProvider.currentEntry()
        #expect(entry.snapshot?.hikeID == second.hikeID)
        #expect(entry.snapshot?.title == "Second")
    }

    @Test("a live fix arrives as progress, not as raw coordinates")
    func liveFixIsCarriedThrough() throws {
        let fix = SharedTrailSnapshot.LiveFix(
            coordinate: .init(latitude: 47.6320, longitude: 12.8620),
            distanceAlongRouteMeters: 2100,
            offRouteMeters: 4,
            timestamp: Date(timeIntervalSince1970: 1_750_000_000)
        )
        SharedStore.save(Self.snapshot(liveFix: fix))

        let entry = TrailWidgetProvider.currentEntry(date: fix.timestamp)
        let snapshot = try #require(entry.snapshot)
        #expect(snapshot.liveFix?.distanceAlongRouteMeters == 2100)
        #expect(snapshot.fractionComplete == 0.5)
        #expect(snapshot.statusText.contains("%"))
    }

    // MARK: The empty state

    @Test("with nothing stored the entry is empty rather than invented")
    func emptyStoreProducesAnEmptyEntry() {
        SharedStore.clear()
        try? SharedStore.clearRecording()

        let entry = TrailWidgetProvider.currentEntry()

        #expect(entry.snapshot == nil)
        #expect(entry.basemaps == nil)
        #expect(entry.deepLinkURL == nil, "there is no trail to open, so a tap should just launch the app")
    }

    @Test("clearing the store empties the next timeline")
    func clearingEmptiesTheTimeline() throws {
        SharedStore.save(Self.snapshot())
        #expect(TrailWidgetProvider.currentEntry().snapshot != nil, "precondition: a trail was showing")

        SharedStore.clear()
        try? SharedStore.clearRecording()

        let timeline = TrailWidgetProvider.timeline(from: TrailWidgetProvider.currentEntry())
        #expect(try #require(timeline.entries.first).snapshot == nil, "a deselected trail must not linger")
    }

    @Test("the placeholder is generic data, not whatever is stored")
    func placeholderIsNeverRealData() throws {
        let stored = Self.snapshot(title: "Somebody's real trail")
        SharedStore.save(stored)

        let placeholder = try #require(TrailWidgetProvider.placeholderEntry().snapshot)

        #expect(placeholder.hikeID != stored.hikeID)
        #expect(placeholder.title != stored.title)
        #expect(placeholder.polyline.count > 1, "it still has to draw as a trail")
    }

    // MARK: Basemap pairing

    @Test("an entry picks up the basemaps rendered for its own trail")
    func basemapsArePairedWithTheirTrail() throws {
        let stored = Self.snapshot()
        SharedStore.save(stored)
        SharedStore.saveBasemapSet(Self.basemapSet(for: stored.hikeID))

        let entry = TrailWidgetProvider.currentEntry()

        let basemaps = try #require(entry.basemaps)
        #expect(basemaps.hikeID == stored.hikeID)
        #expect(basemaps.images.count == 1)
    }

    @Test("another trail's basemaps are not drawn under this one")
    func basemapsFromAnotherTrailAreRefused() {
        let stored = Self.snapshot()
        SharedStore.save(stored)
        SharedStore.saveBasemapSet(Self.basemapSet(for: UUID()))

        #expect(TrailWidgetProvider.currentEntry().basemaps == nil)
    }

    /// A trail selected offline has no images yet.
    @Test("a trail with no rendered map still produces an entry")
    func missingBasemapsStillDrawTheTrail() throws {
        SharedStore.save(Self.snapshot())

        let entry = TrailWidgetProvider.currentEntry()

        #expect(entry.basemaps == nil)
        #expect(try #require(entry.snapshot).polyline.count > 1, "the trail is still there to draw")
    }

    @Test("deselecting leaves a widget pinned to the trail its map")
    func deselectingSparesAPinnedTrailsMap() throws {
        let stored = Self.snapshot()
        SharedStore.save(stored)
        SharedStore.saveBasemapSet(Self.basemapSet(for: stored.hikeID))

        SharedStore.clear()

        #expect(TrailWidgetProvider.currentEntry().basemaps == nil)
        let pinned = TrailWidgetProvider.currentEntry(pinnedTo: stored.hikeID)
        #expect(try #require(pinned.basemaps).hikeID == stored.hikeID)
    }

    // MARK: Families

    @Test("the widget offers the iPhone Home Screen and Lock Screen sizes")
    func supportedFamiliesMatchTheiPhoneSurface() {
        #expect(TrailWidget.systemFamilies == [.systemSmall, .systemMedium, .systemLarge])
        #expect(
            TrailWidget.accessoryFamilies == [
                .accessoryCircular,
                .accessoryRectangular,
                .accessoryInline,
            ]
        )
        #expect(
            TrailWidget.supportedFamilies
                == TrailWidget.systemFamilies + TrailWidget.accessoryFamilies
        )
        // An iPad's alone, and without a basemap its size — see TrailWidget.systemFamilies.
        #expect(!TrailWidget.supportedFamilies.contains(.systemExtraLarge))
        #expect(Set(TrailWidget.supportedFamilies).count == TrailWidget.supportedFamilies.count)
    }

    /// An accessory family in `systemContent` would ask for a map layout and a
    /// container background that a Lock Screen slot has no room for.
    @Test("no family is both a Home Screen and a Lock Screen size")
    func theTwoHalvesDoNotOverlap() {
        #expect(Set(TrailWidget.systemFamilies).isDisjoint(with: TrailWidget.accessoryFamilies))
    }

    @Test("every Home Screen family has a layout")
    func everyFamilyHasALayout() {
        #expect(TrailWidget.systemFamilies.contains(.systemSmall))
        for family in TrailWidget.systemFamilies {
            let layout = TrailWidgetLayout(family: family)
            #expect(layout.routeLineWidth > 0, "\(family)")
            #expect(layout.padding > 0, "\(family)")
            #expect(layout.metricLimit > 0, "\(family)")
        }
    }

    @Test("the small family is drawn more tightly than the larger ones")
    func smallFamilyIsTighter() {
        let small = TrailWidgetLayout(family: .systemSmall)
        for family in TrailWidget.systemFamilies where family != .systemSmall {
            let larger = TrailWidgetLayout(family: family)
            #expect(small.routeLineWidth < larger.routeLineWidth, "\(family)")
            #expect(small.padding < larger.padding, "\(family)")
            #expect(small.metricLimit < larger.metricLimit, "\(family)")
            #expect(
                larger.routeLineWidth == TrailWidgetLayout(family: .systemMedium).routeLineWidth,
                "the larger sizes draw the same trail"
            )
        }
    }

    @Test("wider families carry more stat chips than the small one")
    func widerFamiliesCarryMoreChips() {
        let limits = [WidgetFamily.systemSmall, .systemMedium, .systemLarge]
            .map { family in TrailWidgetLayout(family: family).metricLimit }

        #expect(limits == limits.sorted())
        #expect(limits.first != limits.last, "otherwise the size makes no difference")
        #expect(
            TrailWidgetLayout(family: .systemLarge).metricLimit
                == TrailWidgetLayout(family: .systemMedium).metricLimit,
            "there is nothing further to add past the pair"
        )
    }

    @Test("a trail with elevations draws elevation chips on every Home Screen family")
    func elevationsAreDrawnOnEveryFamily() throws {
        let stored = Self.snapshot()
        for family in TrailWidget.systemFamilies {
            let limit = TrailWidgetLayout(family: family).metricLimit
            let metrics = stored.metrics(limit: limit)
            #expect(try #require(metrics.first).kind == .ascent, "\(family)")
            #expect(metrics.count <= limit, "\(family)")
        }
    }

    @Test("no Home Screen family asks for more than the three chips there are")
    func noFamilyAsksForMoreThanTheThree() {
        let live = Self.snapshot(
            liveFix: .init(
                coordinate: .init(latitude: 47.6320, longitude: 12.8620),
                distanceAlongRouteMeters: 2000,
                offRouteMeters: 4,
                timestamp: Date(timeIntervalSince1970: 1_750_000_000),
                elevationMeters: 740
            )
        )
        for family in TrailWidget.systemFamilies {
            let limit = TrailWidgetLayout(family: family).metricLimit
            #expect(limit <= 3, "\(family)")
            #expect(live.metrics(limit: limit).count == limit, "\(family)")
        }
    }

    // MARK: Deep linking

    @Test("tapping a shown trail opens that trail")
    func deepLinkNamesTheShownTrail() throws {
        let stored = Self.snapshot()
        SharedStore.save(stored)

        let url = try #require(TrailWidgetProvider.currentEntry().deepLinkURL)

        #expect(TrailWidgetDeepLink.destination(from: url) == .hike(stored.hikeID))
    }

    // MARK: The stats the entry carries

    @Test("the elevation figures survive the trip through the App Group")
    func elevationsSurviveTheStore() throws {
        let stored = Self.snapshot()
        SharedStore.save(stored)

        let loaded = try #require(TrailWidgetProvider.currentEntry().snapshot)

        #expect(loaded.elevationGainMeters == stored.elevationGainMeters)
        #expect(loaded.elevationLossMeters == stored.elevationLossMeters)
        #expect(loaded.elevationHighMeters == stored.elevationHighMeters)
        #expect(loaded.metrics(limit: 4) == stored.metrics(limit: 4))
    }

    @Test("the gallery placeholder shows the chips a real trail would")
    func placeholderIsRepresentative() {
        let limit = TrailWidgetLayout(family: .systemMedium).metricLimit
        let gallery = TrailWidgetProvider.placeholderEntry().snapshot?.metrics(limit: limit) ?? []
        #expect(gallery.map(\.kind) == [.ascent, .length])
        #expect(
            TrailWidgetProvider.followedPlaceholderSnapshot.metrics(limit: limit).map(\.kind)
                == [.ascent, .length, .currentElevation]
        )
    }
}
}
