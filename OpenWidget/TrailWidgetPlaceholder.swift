//
//  TrailWidgetPlaceholder.swift
//  OpenWidget
//
//  The stand-in trail the widget gallery and the redacted placeholder draw,
//  never a real hike.
//

import Foundation
import OpenHikesShared
import SwiftUI

extension TrailWidgetProvider {
    /// The stand-in route, above the Königssee in Berchtesgaden, the valley the
    /// App Store frames are staged in (`Scripts/screenshots.sh`).
    ///
    /// The gallery draws a real basemap under it, so it has to be somewhere that
    /// looks like a hike, and its figures are the ones the real route has. Moving
    /// any of these means running `Scripts/placeholder-basemaps.sh` again;
    /// `TrailWidgetPlaceholderBasemapTests` fails until then.
    private enum Placeholder {
        static let totalDistanceMeters: Double = 2614
        static let elevationLowMeters: Double = 603
        static let elevationHighMeters: Double = 985
        static let elevationGainMeters: Double = 420
        static let elevationLossMeters: Double = 38
        static let lat0: Double = 47.5860
        static let lon0: Double = 12.9880
        static let lat1: Double = 47.5895
        static let lon1: Double = 12.9955
        static let lat2: Double = 47.5925
        static let lon2: Double = 13.0035
        static let lat3: Double = 47.5958
        static let lon3: Double = 13.0112
        static let lat4: Double = 47.5985
        static let lon4: Double = 13.0175
        /// Part-walked state, for the preview that has to draw every element.
        static let walkedFraction: Double = 0.62
        static let walkedElevationMeters: Double = 812
        static let offRouteMeters: Double = 8
        static let fixAgeSeconds: Double = -90
        /// The walk the Trail Stats gallery draws, at a hiker's pace up a
        /// climb this steep.
        static let walkedSeconds: Double = 2520
        static let secondsLeft: Double = 1680
        // swiftlint:disable no_magic_numbers
        /// The route's heights at even steps, the climb out of the basin.
        static let heights: [Double] = [
            603, 611, 624, 642, 665, 690, 712, 731, 752, 778, 801, 812, 826, 849, 871,
            889, 902, 897, 911, 934, 952, 968, 979, 985,
        ]
        // swiftlint:enable no_magic_numbers
    }

    /// It carries heights, so that the gallery shows the chips and the ribbon a
    /// real trail draws.
    static let placeholderSnapshot = SharedTrailSnapshot(
        hikeID: UUID(),
        title: String(localized: "Trail"),
        tintHex: "#1B7F3B",
        totalDistanceMeters: Placeholder.totalDistanceMeters,
        polyline: [
            .init(latitude: Placeholder.lat0, longitude: Placeholder.lon0),
            .init(latitude: Placeholder.lat1, longitude: Placeholder.lon1),
            .init(latitude: Placeholder.lat2, longitude: Placeholder.lon2),
            .init(latitude: Placeholder.lat3, longitude: Placeholder.lon3),
            .init(latitude: Placeholder.lat4, longitude: Placeholder.lon4),
        ],
        elevationLowMeters: Placeholder.elevationLowMeters,
        elevationHighMeters: Placeholder.elevationHighMeters,
        elevationGainMeters: Placeholder.elevationGainMeters,
        elevationLossMeters: Placeholder.elevationLossMeters,
        elevationProfileMeters: Placeholder.heights
    )

    /// The same climb, part-walked. Only a preview draws it, with the chips, the
    /// line of words and the ribbon on screen at once.
    static let followedPlaceholderSnapshot: SharedTrailSnapshot = {
        var snapshot = placeholderSnapshot
        snapshot.title = "Jenner Ridge"
        snapshot.liveFix = SharedTrailSnapshot.LiveFix(
            coordinate: .init(latitude: Placeholder.lat2, longitude: Placeholder.lon2),
            distanceAlongRouteMeters: Placeholder.totalDistanceMeters * Placeholder.walkedFraction,
            offRouteMeters: Placeholder.offRouteMeters,
            timestamp: .now.addingTimeInterval(Placeholder.fixAgeSeconds),
            elevationMeters: Placeholder.walkedElevationMeters
        )
        return snapshot
    }()

    /// The followed trail with a walk along it, for the Trail Stats widget's
    /// gallery.
    static let walkedPlaceholderSnapshot: SharedTrailSnapshot = {
        var snapshot = followedPlaceholderSnapshot
        let left = 1 - Placeholder.walkedFraction
        snapshot.walk = SharedTrailSnapshot.Walk(
            state: .active,
            coveredFraction: Placeholder.walkedFraction,
            furthestDistanceMeters: Placeholder.totalDistanceMeters * Placeholder.walkedFraction,
            activeSeconds: Placeholder.walkedSeconds,
            startedAt: snapshot.updatedAt.addingTimeInterval(-Placeholder.walkedSeconds),
            secondsLeft: Placeholder.secondsLeft,
            metersLeft: Placeholder.totalDistanceMeters * left,
            ascentLeftMeters: Placeholder.elevationHighMeters - Placeholder.walkedElevationMeters
        )
        return snapshot
    }()
}
