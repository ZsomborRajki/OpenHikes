//
//  SeededRecordingFixture.swift
//  OpenHikes
//
//  A recording under way, behind `--ui-test-seed-recording=<GPX name>`,
//  because the recording screen's figures are worth reading only after minutes
//  of fixes at a walk's pace.
//
//  This writes what a crash would have left behind, a ``TrackJournal`` holding
//  the opening stretch of a bundled GPX re-timed to end a moment ago, and
//  ``HikeRecorder``'s own recovery resumes it. So every figure on the screen
//  is the recorder's own. Compiled only into `DEBUG`.

import CoreLocation
import Foundation
import OpenHikesData

#if DEBUG
nonisolated enum SeededRecordingFixture {
    /// How far into the route the walker has got: just short of the Kühroint
    /// alm on the Königssee fixture, some seven hundred metres of climb in.
    static let walkedMeters = 4200.0
    /// How long ago the last point was taken. Recent enough that recovery
    /// resumes the recording instead of asking
    /// (``HikeRecorder/finishRecovery(session:journal:recoveryLastUpdatedAt:automaticallyResume:)``),
    /// and long enough that the scenario's first live fix reads as a walk.
    static let lastPointAge: TimeInterval = 15
    /// The accuracy every point is given, the figure the UI tests' simulated
    /// locations carry.
    static let horizontalAccuracy = 5.0

    /// Writes the recording into `directory`, the recorder's journal directory
    /// for this launch, and answers whether there is one to recover.
    static func write(fixture name: String, into directory: URL, now: Date = .now) async -> Bool {
        guard let url = Bundle.main.url(forResource: name, withExtension: "gpx"),
              let track = try? GPXImport.loadAll(from: url).tracks.first else { return false }
        let points = recordedPoints(of: track.route, upTo: walkedMeters, endingAt: now - lastPointAge)
        guard let first = points.first else { return false }
        let journal = TrackJournal(directory: directory)
        do {
            try await journal.start(sessionID: UUID(), startedAt: first.timestamp)
            for point in points {
                try await journal.append(point)
            }
            try await journal.flush()
            try await journal.close()
            return true
        } catch {
            return false
        }
    }

    /// Takes the permissions off the recording's files, which can then be
    /// deleted and not read, as before the phone's first unlock.
    static func makeUnreadable(in directory: URL) {
        let journal = TrackJournal(directory: directory)
        for url in [journal.journalURL, journal.metadataURL] {
            try? FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: url.path)
        }
    }

    /// The route's points up to `meters` along it, each moved by the same
    /// amount so the last of them was taken at `end`.
    ///
    /// The file's own clock is kept, because its pace and its rests are what
    /// make the moving time and the two speeds differ as a walk's do. A route
    /// with a point that carries no time gives nothing.
    static func recordedPoints(
        of route: [RouteCoordinate],
        upTo meters: Double,
        endingAt end: Date
    ) -> [RecordingPoint] {
        let stretch = route.prefix(walking: meters)
        guard let last = stretch.last?.timestamp,
              stretch.allSatisfy({ $0.timestamp != nil }) else { return [] }
        let shift = end.timeIntervalSince(last)
        return stretch.compactMap { point in
            point.timestamp.map { taken in
                RecordingPoint(
                    latitude: point.latitude,
                    longitude: point.longitude,
                    timestamp: taken.addingTimeInterval(shift),
                    horizontalAccuracy: horizontalAccuracy,
                    elevation: point.elevation
                )
            }
        }
    }
}

nonisolated extension [RouteCoordinate] {
    /// The route as far as `meters` along it: its first point, and every one
    /// after it up to the last that is no further than that.
    /// ``SeededCommunityTransport`` cuts its walk by it too.
    func prefix(walking meters: Double) -> Self {
        var walked = 0.0
        var kept: Self = []
        for point in self {
            if let previous = kept.last {
                walked += RouteGeometry.distanceMeters(from: previous.clCoordinate, to: point.clCoordinate)
                guard walked <= meters else { break }
            }
            kept.append(point)
        }
        return kept
    }
}
#endif
