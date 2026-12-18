//
//  TrailStatsLayoutTests.swift
//  OpenWidgetTests
//
//  Where the Trail Stats widget puts its map, and what the map draws. The
//  figures and the background are laid out apart and agree only because both
//  ask `TrailStatsLayout`, so its arithmetic is the one thing between a
//  panel and a map that does not line up with it.
//

import CoreGraphics
import Foundation
@testable import OpenHikesShared
import SwiftUI
import Testing
import WidgetKit

@Suite("Trail stats layout")
struct TrailStatsLayoutTests {
    private static let polyline: [SharedTrailSnapshot.CodableCoordinate] = [
        .init(latitude: 47.63, longitude: 12.86),
        .init(latitude: 47.64, longitude: 12.87),
        .init(latitude: 47.65, longitude: 12.88),
    ]

    @Test("the widget is offered at the two sizes with room for figures and a map")
    func familiesAreMediumAndLarge() {
        #expect(TrailStatsWidget.supportedFamilies == [.systemMedium, .systemLarge])
    }

    @Test("the two widgets are told apart by kind, and neither kind moves")
    func kindsAreStable() {
        #expect(TrailWidgetKind.id == "TrailWidget")
        #expect(TrailWidgetKind.statsID == "TrailStatsWidget")
        #expect(TrailWidgetKind.all == [TrailWidgetKind.id, TrailWidgetKind.statsID])
    }

    @Test("a medium widget's map is its trailing three tenths, at its whole height")
    func mediumPanel() {
        let layout = TrailStatsLayout(family: .systemMedium, size: CGSize(width: 338, height: 158))
        #expect(layout.panel == CGSize(width: 101, height: 158))
        #expect(!layout.isLarge)
    }

    /// One rendered map serves both sizes, so the large size's tile is the
    /// shape that map was rendered at.
    @Test("a large widget's map keeps the upright map's shape, in the corner")
    func largePanel() {
        let layout = TrailStatsLayout(family: .systemLarge, size: CGSize(width: 338, height: 354))
        #expect(layout.isLarge)
        #expect(layout.panel == CGSize(width: 101, height: 158))
        let variant = TrailBasemapVariant.best(forAspectRatio: layout.panel.width / layout.panel.height)
        #expect(variant == .tall)
    }

    @Test("a short large widget never gives the map more than half its height")
    func largePanelIsCapped() {
        let layout = TrailStatsLayout(family: .systemLarge, size: CGSize(width: 338, height: 200))
        #expect(layout.panel == CGSize(width: 101, height: 100))
    }

    @Test("a widget with no size has no panel, and nothing negative")
    func emptySize() {
        #expect(TrailStatsLayout(family: .systemMedium, size: .zero).panel == .zero)
        #expect(TrailStatsLayout(family: .systemLarge, size: .zero).panel == .zero)
    }

    // MARK: The map

    @Test("a trail's panel draws its rendered map, in the trail's own color")
    func trailMap() {
        var snapshot = TrailWidgetProvider.placeholderSnapshot
        snapshot.tintHex = "#FF9500FF"
        let map = TrailStatsMap(trail: snapshot, basemaps: TrailWidgetPlaceholderBasemaps.set)
        #expect(map.hasMap)
        #expect(map.polyline == snapshot.polyline)
        #expect(map.liveFix == nil)
        #expect(map.tint == Color(hex: "#FF9500FF"))

        #expect(!TrailStatsMap(trail: snapshot, basemaps: nil).hasMap)
    }

    /// A map is rendered for a line that stays where it is, and a recording's
    /// trace does not.
    @Test("a recording's panel is its trace alone, with the hiker at its end")
    func recordingMap() {
        let recording = SharedRecordingSnapshot(
            sessionID: UUID(),
            startedAt: Date(timeIntervalSince1970: 1_750_000_000),
            distanceMeters: 1400,
            pointCount: 320,
            polyline: Self.polyline
        )
        let map = TrailStatsMap(recording: recording)
        #expect(!map.hasMap)
        #expect(map.basemaps == nil)
        #expect(map.liveFix == Self.polyline.last)
        #expect(map.pauseIndices.isEmpty)
    }

    // MARK: The profile

    /// The hiker's mark and the line are placed by one function, so the mark
    /// cannot stand off the line it marks.
    @Test("the profile's line runs the chart's width, highest at the top")
    func profilePoints() throws {
        let profile = try #require(TrailStatsProfile(heights: [600, 1000, 800]))
        let size = CGSize(width: 300, height: 60)

        let start = TrailStatsProfileChart.point(at: 0, of: profile, in: size)
        let summit = TrailStatsProfileChart.point(at: 0.5, of: profile, in: size)
        let end = TrailStatsProfileChart.point(at: 1, of: profile, in: size)

        #expect(start.x == 0)
        #expect(summit.x == 150)
        #expect(end.x == 300)
        #expect(summit.y < end.y)
        #expect(end.y < start.y)
        #expect(summit.y >= 0)
        #expect(start.y <= size.height)
        // Past either end is the end.
        #expect(TrailStatsProfileChart.point(at: 4, of: profile, in: size) == end)
        #expect(TrailStatsProfileChart.point(at: -1, of: profile, in: size) == start)
    }

    @Test("the gallery shows a walk under way, with every figure the widget has")
    func galleryShowsAWalk() {
        let entry = TrailWidgetProvider(gallery: .walk).galleryEntry()
        let snapshot = entry.snapshot
        #expect(snapshot?.walk?.state == .active)
        #expect(snapshot?.statsGrid().count == TrailStatsFigures.gridLimit)
        #expect(snapshot?.statsProfile?.position != nil)
        #expect(entry.basemaps == TrailWidgetPlaceholderBasemaps.set)
        #expect(entry.recordingSnapshot == nil)
        // The Trail widget's gallery is unchanged: the trail, with nobody on it.
        #expect(TrailWidgetProvider().galleryEntry().snapshot?.walk == nil)
    }
}
