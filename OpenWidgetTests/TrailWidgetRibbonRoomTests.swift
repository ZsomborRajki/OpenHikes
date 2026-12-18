//
//  TrailWidgetRibbonRoomTests.swift
//  OpenWidgetTests
//
//  The Trail widget's ribbon under the line the widget draws: trails of
//  every lie, climbing every way, with the hiker at either end and in the
//  middle, in each size Apple makes a widget, over maps framed as the
//  renderer frames them. Whatever the ribbon's height comes out as, its
//  outline and the hiker's mark on it stand under everything on the line.
//

import CoreGraphics
import Foundation
@testable import OpenHikesShared
import SwiftUI
import Testing
import WidgetKit

// swiftlint:disable no_magic_numbers

@Suite("Trail widget ribbon room")
@MainActor
struct TrailWidgetRibbonRoomTests {
    private typealias Coordinate = SharedTrailSnapshot.CodableCoordinate

    /// The sizes of a widget on every iPhone the app runs on.
    private static let sizes: [(family: WidgetFamily, size: CGSize)] = [
        (.systemSmall, CGSize(width: 148, height: 148)),
        (.systemSmall, CGSize(width: 155, height: 155)),
        (.systemSmall, CGSize(width: 158, height: 158)),
        (.systemSmall, CGSize(width: 169, height: 169)),
        (.systemSmall, CGSize(width: 170, height: 170)),
        (.systemMedium, CGSize(width: 321, height: 148)),
        (.systemMedium, CGSize(width: 329, height: 155)),
        (.systemMedium, CGSize(width: 338, height: 158)),
        (.systemMedium, CGSize(width: 360, height: 169)),
        (.systemMedium, CGSize(width: 364, height: 170)),
        (.systemLarge, CGSize(width: 321, height: 324)),
        (.systemLarge, CGSize(width: 329, height: 345)),
        (.systemLarge, CGSize(width: 338, height: 354)),
        (.systemLarge, CGSize(width: 360, height: 379)),
        (.systemLarge, CGSize(width: 364, height: 382)),
    ]

    private static let north = 47.60, south = 47.56, west = 13.00, middle = 13.03, east = 13.06

    private static func at(_ latitude: Double, _ longitude: Double) -> Coordinate {
        Coordinate(latitude: latitude, longitude: longitude)
    }

    /// Three points each, so the hiker can stand on the middle one.
    private static let trails: [String: [Coordinate]] = [
        "southward": [at(north, west), at(47.58, west), at(south, west)],
        "northward": [at(south, west), at(47.58, west), at(north, west)],
        "eastward": [at(north, west), at(north, middle), at(north, east)],
        "down and along the foot": [at(north, west), at(south, west), at(south, east)],
        "along the foot and up": [at(south, west), at(south, east), at(north, east)],
        "down and up": [at(north, west), at(south, middle), at(north, east)],
        "up and down": [at(south, west), at(north, middle), at(south, east)],
        "slantwise": [at(north, west), at(47.58, middle), at(south, east)],
    ]

    private static let climbs: [[Double]] = [
        [600, 800, 1000], [1000, 800, 600], [600, 1000, 600], [1000, 600, 1000], [700, 700, 700],
    ]

    /// The system's margin round a Home Screen widget's content.
    private static let margin: Double = 16

    /// What two sums of the same figures can differ by.
    private static let slack = 1e-9

    /// The maps the renderer makes of `trail`: one of each shape, framed
    /// round it.
    private static func basemaps(of trail: [Coordinate]) throws -> TrailBasemapSet {
        let coverage = try #require(UnitMercatorRect(bounding: trail))
        let images = TrailBasemapVariant.allCases.map { variant in
            TrailBasemap(
                fileName: "\(variant.rawValue).jpg",
                variant: variant,
                appearance: .light,
                pixelWidth: Int(variant.pointSize.width) * 2,
                pixelHeight: Int(variant.pointSize.height) * 2,
                visibleRect: coverage.framed(toAspectRatio: variant.aspectRatio)
            )
        }
        return TrailBasemapSet(hikeID: UUID(), coverage: coverage, images: images)
    }

    /// The widget for `trail`, with the hiker on its point `hiker`.
    private static func content(
        _ trail: [Coordinate],
        climb: [Double],
        hiker: Int?,
        family: WidgetFamily
    ) throws -> TrailWidgetContent {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        return TrailWidgetContent(
            snapshot: SharedTrailSnapshot(
                hikeID: UUID(),
                title: "Ridge",
                tintHex: "#34C759FF",
                totalDistanceMeters: 8000,
                polyline: trail,
                elevationProfileMeters: climb,
                liveFix: hiker.map { index in
                    .init(
                        coordinate: trail[index],
                        distanceAlongRouteMeters: 4000 * Double(index),
                        offRouteMeters: 0,
                        timestamp: now
                    )
                },
                updatedAt: now
            ),
            basemaps: try basemaps(of: trail),
            weather: nil,
            family: family,
            now: now
        )
    }

    /// One ribbon as the widget stands it on its edge, and what is over it.
    private struct Stood {
        let ribbon: TrailWidgetRibbon
        let height: Double
        let room: TrailLineRoom
        let width: Double
        let sideInset: Double

        /// How far up from the widget's bottom edge the ribbon's ground is
        /// drawn at `level`.
        func ground(at level: Double) -> Double {
            let frame = TrailWidgetRibbon.Metrics.frame
            return frame.floorInset + level * (height - frame.topInset - frame.floorInset)
        }

        func level(at place: Double) -> Double {
            ribbon.profile.level(at: ((place - sideInset) / (width - sideInset * 2)).clamped(to: 0...1))
        }

        /// How far the ribbon's outline, or the hiker's mark, stands into
        /// what is drawn over it, at its worst: less than nothing by as
        /// much as it is clear.
        var overlap: Double {
            var worst = -Double.infinity
            // A quarter of a point apart, which lands on a summit standing
            // half-way between two whole points.
            for place in stride(from: 0, through: width, by: 0.25) {
                let top = ground(at: level(at: place)) + TrailWidgetRibbon.Metrics.edgeWidth / 2
                worst = max(worst, top - room.least(over: place...place))
            }
            if let way = ribbon.wayBehind {
                let reach = TrailWidgetRibbon.Metrics.markRingDiameter / 2
                let mark = TrailWidgetRibbon.mark(
                    of: way,
                    on: ribbon.profile,
                    in: CGSize(width: width, height: height),
                    sideInset: sideInset
                )
                let top = ground(at: ribbon.profile.level(at: way.position)) + reach
                worst = max(worst, top - room.least(over: (mark.x - reach)...(mark.x + reach)))
            }
            return worst
        }
    }

    private static func stood(
        _ trail: [Coordinate],
        climb: [Double],
        hiker: Int?,
        family: WidgetFamily,
        size: CGSize
    ) throws -> Stood {
        let content = try content(trail, climb: climb, hiker: hiker, family: family)
        let profile = try #require(content.snapshot.statsProfile)
        let sideInset = margin + TrailWidgetLayout(family: family).padding
        let edge = content.edgeRibbon(profile, in: size, sideInset: sideInset, appearance: .light)
        return Stood(
            ribbon: edge.ribbon,
            height: edge.height,
            room: try #require(content.map.lineRoom(in: size, appearance: .light)),
            width: size.width,
            sideInset: sideInset
        )
    }

    @Test("in every size of widget the ribbon and the hiker's mark stand under everything drawn on the line")
    func ribbonStaysUnderTheLine() throws {
        var lowered = 0, full = 0
        for (name, trail) in Self.trails {
            for climb in Self.climbs {
                for hiker in [nil, 0, 1, 2] {
                    for (family, size) in Self.sizes {
                        let layout = TrailWidgetLayout(family: family)
                        let stood = try Self.stood(trail, climb: climb, hiker: hiker, family: family, size: size)
                        let what: Comment = "\(name), \(climb), hiker \(hiker ?? -1), \(size)"

                        #expect(stood.height >= layout.leastRibbonHeight, what)
                        #expect(stood.height <= layout.ribbonHeight, what)
                        #expect(stood.overlap <= 0, what)
                        // Above its least, it is clear by what it keeps.
                        if stood.height > layout.leastRibbonHeight {
                            #expect(stood.overlap <= -TrailWidgetRibbon.Metrics.clearance + Self.slack, what)
                        }
                        if stood.height < layout.ribbonHeight { lowered += 1 } else { full += 1 }
                    }
                }
            }
        }
        // Both happen, or the sweep held nothing to either.
        #expect(lowered > 0)
        #expect(full > 0)
    }

    /// The trail the fixed height stood in: one that fills a medium
    /// widget's map from top to bottom, with 9.7 points under its end mark,
    /// in the middle of the widget.
    @Test("a medium widget's ribbon is lowered where its highest ground is under a trail's end at the map's foot")
    func mediumWidgetUnderATrailThatFillsIt() throws {
        let trail = try #require(Self.trails["southward"])
        let size = CGSize(width: 321, height: 148)
        let peak = try Self.stood(trail, climb: [600, 1000, 600], hiker: nil, family: .systemMedium, size: size)
        let least = peak.room.least(over: 0...321)
        #expect(least > 9.5)
        #expect(least < 9.9)
        #expect(peak.height < 16)
        #expect(peak.height > 9)
        // The ribbon's highest point keeps its clearance from the mark,
        // and no more than that.
        #expect(peak.overlap <= -TrailWidgetRibbon.Metrics.clearance + Self.slack)
        #expect(peak.overlap > -TrailWidgetRibbon.Metrics.clearance - 0.3)

        // With its lowest ground there instead, the ribbon is at its floor
        // under the mark, and stands at its full height.
        let valley = try Self.stood(trail, climb: [1000, 600, 1000], hiker: nil, family: .systemMedium, size: size)
        #expect(valley.height == 16)
        #expect(valley.overlap <= 0)
    }

    /// The line along the map's foot is over the ribbon's rising ground,
    /// and its end mark over the highest of it. The bigger phones' widgets
    /// leave more under the line, and theirs keeps its full height.
    @Test("under a trail along the map's foot, a medium widget's ribbon is lowered by no more than it must be")
    func loweredRibbonKeepsItsClearance() throws {
        let trail = try #require(Self.trails["down and along the foot"])
        var lowered = 0
        for (family, size) in Self.sizes where family == .systemMedium {
            let stood = try Self.stood(trail, climb: [600, 800, 1000], hiker: nil, family: family, size: size)
            #expect(stood.overlap <= -TrailWidgetRibbon.Metrics.clearance + Self.slack, "\(size)")
            guard stood.height < 16 else { continue }
            lowered += 1
            #expect(stood.height > 9, "\(size)")
            #expect(stood.overlap > -TrailWidgetRibbon.Metrics.clearance - 0.3, "\(size)")
        }
        #expect(lowered >= 3)
    }
}

// swiftlint:enable no_magic_numbers
