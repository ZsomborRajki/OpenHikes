//
//  SeededLibraryFixture.swift
//  OpenHikes
//
//  A library with several hikes in it, for UI tests and in `DEBUG` builds
//  alone.
//
//  `--ui-test-seed-hikes=<count>` adds thin ones for tests about a *list*: a
//  title, a date and one shared route. The dates descend by a day, so *Seeded
//  Trail 1* is the newest and the row a date-ordered list draws first.
//
//  `--ui-test-seed-nearby-trails` is for tests about the map, which would draw
//  one shared route as one line: three trails that start within a kilometre of
//  one another at the Königssee.
//

import Foundation
import OpenHikesData
import SwiftData

#if DEBUG
nonisolated enum SeededLibraryFixture {
    /// The bundled GPX the bare hikes share: a list's row reads a distance
    /// rather than a shape. Geometry in this project comes from a file, never
    /// from coordinates written by hand.
    private static let sharedRoute = "ThumseeLoopFast"

    /// Midnight `daysAgo` days back, through `Calendar`: a fixture dated by a
    /// seconds offset drifts against the clock the row formats it with.
    private static func date(daysAgo: Int) -> Date {
        let calendar = Calendar.current
        let midnight = calendar.startOfDay(for: .now)
        return calendar.date(byAdding: .day, value: -daysAgo, to: midnight) ?? midnight
    }

    @MainActor
    static func seed(count: Int, in context: ModelContext) {
        guard count > 0,
              let url = Bundle.main.url(forResource: sharedRoute, withExtension: "gpx"),
              let track = try? GPXImport.loadAll(from: url).tracks.first else { return }
        for index in 0..<count {
            let hike = Hike(
                title: "Seeded Trail \(index + 1)",
                distanceMeters: track.distanceMeters,
                route: track.route
            )
            // Descending, so the numbering reads down a newest-first list.
            hike.date = Self.date(daysAgo: index)
            context.insert(hike)
        }
        try? context.save()
    }

    /// Newest first: the bundled GPX each walks, and its title. The same files
    /// the *Community* tab's showcase draws (`SeededCommunityShowcase`).
    static let nearbyTrails: [(fixture: String, title: String)] = [
        ("KoenigsseeMalerwinkel", "Malerwinkel Loop"),
        ("KoenigsseeRinnkendlsteig", "Rinnkendlsteig"),
        ("KoenigsseeGotzenalm", "Gotzenalm"),
    ]

    /// Colored a third of the wheel apart, so no two lines can be taken for one
    /// another.
    @MainActor
    static func seedNearbyTrails(in context: ModelContext) {
        for (index, trail) in nearbyTrails.enumerated() {
            guard let url = Bundle.main.url(forResource: trail.fixture, withExtension: "gpx"),
                  let track = try? GPXImport.loadAll(from: url).tracks.first else { continue }
            context.insert(Hike(
                title: trail.title,
                distanceMeters: track.distanceMeters,
                date: Self.date(daysAgo: index),
                tintHex: RouteTint.color(hue: Double(index) / Double(nearbyTrails.count)).hexRGBA,
                route: track.route
            ))
        }
        try? context.save()
    }
}
#endif
