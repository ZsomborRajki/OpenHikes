//
//  GPXImportDateTests.swift
//  OpenHikesTests
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import Testing

@Suite("GPX import dates")
struct GPXImportDateTests {
    private static let timestampedTrack = """
    <?xml version="1.0" encoding="UTF-8"?>
    <gpx version="1.1" creator="OpenHikesTests" xmlns="http://www.topografix.com/GPX/1/1">
        <metadata><time>2026-06-01T10:00:00.250+02:00</time></metadata>
        <trk><trkseg>
        <trkpt lat="47.6300" lon="12.8600"><time>2026-06-01T10:05:00.125+02:00</time></trkpt>
        <trkpt lat="47.6310" lon="12.8600"><time>2026-06-01T10:06:00.875+02:00</time></trkpt>
        </trkseg></trk>
    </gpx>
    """

    /// The same track written the way a good many real exporters write it:
    /// an ISO-looking `<time>` with no `Z` and no offset. Not conformant —
    /// GPX 1.1 says UTC with a designator — but common enough that refusing
    /// it costs the hike its date, its duration and both of its speeds.
    private static let designatorlessTrack = """
    <?xml version="1.0" encoding="UTF-8"?>
    <gpx version="1.1" creator="OpenHikesTests" xmlns="http://www.topografix.com/GPX/1/1">
        <metadata><time>2020-01-01T09:30:00</time></metadata>
        <trk><trkseg>
        <trkpt lat="47.6300" lon="12.8600"><time>2020-01-01T10:00:00</time></trkpt>
        <trkpt lat="47.6310" lon="12.8600"><time>2020-01-01T10:30:00.500</time></trkpt>
        </trkseg></trk>
    </gpx>
    """

    /// What the device would call the given wall-clock instant, built through
    /// the calendar rather than through the importer's own format style.
    private static func localInstant(
        hour: Int,
        minute: Int,
        second: Int = 0
    ) throws -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return try #require(
            calendar.date(
                from: DateComponents(
                    year: 2020,
                    month: 1,
                    day: 1,
                    hour: hour,
                    minute: minute,
                    second: second
                )
            )
        )
    }

    private func gpxFile() throws -> URL {
        try write(Self.timestampedTrack)
    }

    private func write(_ xml: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("date-\(UUID().uuidString)")
            .appendingPathExtension("gpx")
        try xml.write(
            to: url,
            atomically: true,
            encoding: .utf8
        )
        return url
    }

    @Test("timestamps preserve explicit offsets and fractional seconds")
    func timestampOffsetsAndFractions() throws {
        let track = try GPXImport.load(from: try gpxFile())
        let strategy = Date.ISO8601FormatStyle(
            includingFractionalSeconds: true
        )

        // The first point's, not the file's `<time>` five minutes before it:
        // a timed track is dated by its own clock.
        #expect(
            track.startTime
                == (try strategy.parse("2026-06-01T08:05:00.125Z"))
        )
        #expect(
            track.route[0].timestamp
                == (try strategy.parse("2026-06-01T08:05:00.125Z"))
        )
        #expect(
            track.route[1].timestamp
                == (try strategy.parse("2026-06-01T08:06:00.875Z"))
        )
    }

    /// The regression this exists for: before the local fallback, every one of
    /// these returned `nil` and the whole track came back untimed — no date on
    /// the row, no duration, no speeds — over a missing letter.
    @Test("a timestamp with no zone designator is read as the device's own time")
    func designatorlessTimestampsAreLocal() throws {
        let track = try GPXImport.load(from: try write(Self.designatorlessTrack))

        #expect(track.startTime == (try Self.localInstant(hour: 10, minute: 0)))
        #expect(track.route[0].timestamp == (try Self.localInstant(hour: 10, minute: 0)))
        #expect(
            track.route[1].timestamp
                == (try Self.localInstant(hour: 10, minute: 30))
                    .addingTimeInterval(0.5)
        )
    }

    /// A placeholder stamp is dropped wherever the file puts it: the first
    /// usable point dates the hike, and neither endpoint may distort the
    /// route's clock or cost a position.
    @Test("implausible metadata and endpoint timestamps are dropped", arguments: [
        "0001-01-01T00:00:00Z", "1970-01-01T00:00:00Z", "1989-12-31T00:00:00Z", "9999-01-01T00:00:00Z",
    ])
    func placeholderFirstTimestampIsDropped(stamp: String) throws {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <gpx version="1.1" creator="OpenHikesTests" xmlns="http://www.topografix.com/GPX/1/1">
            <metadata><time>\(stamp)</time></metadata>
            <trk><trkseg>
            <trkpt lat="47.6300" lon="12.8600"><time>\(stamp)</time></trkpt>
            <trkpt lat="47.6310" lon="12.8600"><time>2026-06-01T08:06:00Z</time></trkpt>
            <trkpt lat="47.6320" lon="12.8600"><time>2026-06-01T08:07:00Z</time></trkpt>
            <trkpt lat="47.6330" lon="12.8600"><time>\(stamp)</time></trkpt>
            </trkseg></trk>
        </gpx>
        """
        let track = try GPXImport.load(from: try write(xml))
        let strategy = Date.ISO8601FormatStyle()

        #expect(track.route.count == 4)
        #expect(track.route[0].timestamp == nil)
        #expect(track.route[3].timestamp == nil)
        #expect(track.startTime == (try strategy.parse("2026-06-01T08:06:00Z")))
        let stats = HikeRouteStatistics(distanceMeters: track.distanceMeters, route: track.route)
        #expect(stats.startDate == track.startTime)
        #expect(stats.duration == 60)
    }

    /// A walk on New Year's Eve in a file its writer stamped two days later,
    /// as an export made after the holiday is. Its first point has no time,
    /// so the walk's date is its first *stamped* point. `extraTrack` is
    /// spliced in after the walk, to make it the first of two.
    private static func newYearFile(extraTrack: String = "") -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <gpx version="1.1" creator="OpenHikesTests" xmlns="http://www.topografix.com/GPX/1/1">
            <metadata><time>2026-01-02T09:00:00Z</time></metadata>
            <trk><name>Year end</name><trkseg>
            <trkpt lat="47.6300" lon="12.8600"/>
            <trkpt lat="47.6310" lon="12.8600"><time>2025-12-31T10:00:00Z</time></trkpt>
            <trkpt lat="47.6320" lon="12.8600"><time>2025-12-31T11:00:00Z</time></trkpt>
            </trkseg></trk>\(extraTrack)
        </gpx>
        """
    }

    /// The year an outing is counted in by ``LibraryTotals``, in a calendar
    /// and a zone no device setting can move.
    private static func year(of date: Date?) throws -> Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        return calendar.component(.year, from: try #require(date))
    }

    /// The file's `<time>` is when it was written, or when whatever it holds
    /// began; only the track's own stamps say when this walk was. Taken
    /// first, the file's time filed a December walk under January, in the
    /// library and in Totals (#1709).
    @Test("a timed track is dated by its own first stamp, not by the file's time")
    func timedTrackIsDatedByItsOwnStamps() throws {
        let track = try GPXImport.load(from: try write(Self.newYearFile()))

        #expect(track.startTime == (try Date.ISO8601FormatStyle().parse("2025-12-31T10:00:00Z")))
        #expect(try Self.year(of: track.startTime) == 2025)
    }

    /// A multi-track file always dated each track by its own stamps, so the
    /// same walk was dated two ways depending on what else the file held.
    @Test("a second track changes neither the first track's date nor its year")
    func secondTrackKeepsTheFirstOnesDate() throws {
        let alone = try GPXImport.load(from: try write(Self.newYearFile()))
        let extraTrack = """

            <trk><name>New Year</name><trkseg>
            <trkpt lat="47.7000" lon="12.8800"><time>2026-01-01T10:00:00Z</time></trkpt>
            <trkpt lat="47.7010" lon="12.8800"><time>2026-01-01T11:00:00Z</time></trkpt>
            </trkseg></trk>
        """
        let tracks = try GPXImport.loadAll(from: try write(Self.newYearFile(extraTrack: extraTrack))).tracks

        #expect(tracks.count == 2)
        let first = try #require(tracks.first)
        #expect(first.startTime == alone.startTime)
        #expect(try Self.year(of: first.startTime) == Self.year(of: alone.startTime))
    }

    /// The file's `<time>` stays the fallback: a line with no clock of its
    /// own, such as a planned route, has no other date to give. Read with
    /// its offset and its fraction, as a point's time is.
    @Test("a track with no stamps of its own is dated by the file's time")
    func untimedTrackKeepsTheFilesTime() throws {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <gpx version="1.1" creator="OpenHikesTests" xmlns="http://www.topografix.com/GPX/1/1">
            <metadata><time>2026-06-01T10:00:00.250+02:00</time></metadata>
            <trk><trkseg>
            <trkpt lat="47.6300" lon="12.8600"/>
            <trkpt lat="47.6310" lon="12.8600"/>
            </trkseg></trk>
        </gpx>
        """
        let track = try GPXImport.load(from: try write(xml))
        let strategy = Date.ISO8601FormatStyle(includingFractionalSeconds: true)

        #expect(track.route.allSatisfy { $0.timestamp == nil })
        #expect(track.startTime == (try strategy.parse("2026-06-01T08:00:00.250Z")))
    }

    /// The same fallback in GPX 1.0, whose file time is a child of `<gpx>`.
    @Test("a GPX 1.0 route with no stamps is dated by the file's time", arguments: [
        ("2009-05-01T08:00:00Z", "2009-05-01T08:00:00Z"),
        ("2009-05-01T10:00:00.000+02:00", "2009-05-01T08:00:00Z"),
        ("1970-01-01T00:00:00Z", nil),
    ])
    func untimedGPX10RouteKeepsTheFilesTime(stamp: String, expected: String?) throws {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <gpx version="1.0" creator="GPSBabel" xmlns="http://www.topografix.com/GPX/1/0">
            <time>\(stamp)</time>
            <rte><rtept lat="47.6300" lon="12.8600"/><rtept lat="47.6310" lon="12.8600"/></rte>
        </gpx>
        """
        let track = try GPXImport.load(from: try write(xml))

        #expect(track.startTime == (try expected.map { try Date.ISO8601FormatStyle().parse($0) }))
    }

    /// The fallback is a fallback. A string that does carry a designator has
    /// to keep being read by it, because the lenient grammar accepts one too
    /// and would silently drop the offset — which is the same bug as the one
    /// above, pointing the other way.
    @Test("an explicit designator still wins over the local fallback")
    func explicitDesignatorIsNotReadAsLocal() throws {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <gpx version="1.1" creator="OpenHikesTests" xmlns="http://www.topografix.com/GPX/1/1">
            <trk><trkseg>
            <trkpt lat="47.6300" lon="12.8600"><time>2020-01-01T10:00:00Z</time></trkpt>
            <trkpt lat="47.6310" lon="12.8600"><time>2020-01-01T13:00:00+03:00</time></trkpt>
            </trkseg></trk>
        </gpx>
        """
        let track = try GPXImport.load(from: try write(xml))
        let utc = try Date.ISO8601FormatStyle().parse("2020-01-01T10:00:00Z")

        #expect(track.route[0].timestamp == utc)
        #expect(track.route[1].timestamp == utc)
    }

    /// Leniency has an edge. A `<time>` that isn't a full date and time is
    /// still nothing, rather than a date invented out of whichever fields it
    /// happened to carry.
    @Test("a partial or nonsense timestamp is still no timestamp", arguments: [
        "2020-01-01", "10:00:00", "2020-01-01T10:00", "20200101T100000", "sometime tuesday",
    ])
    func unparsableTimestampsStayAbsent(value: String) throws {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <gpx version="1.1" creator="OpenHikesTests" xmlns="http://www.topografix.com/GPX/1/1">
            <trk><trkseg>
            <trkpt lat="47.6300" lon="12.8600"><time>\(value)</time></trkpt>
            <trkpt lat="47.6310" lon="12.8600"/>
            </trkseg></trk>
        </gpx>
        """
        let track = try GPXImport.load(from: try write(xml))

        #expect(track.route[0].timestamp == nil)
        #expect(track.startTime == nil)
    }

    @Test("parallel imports keep every timestamp")
    func parallelImportsPreserveTimestamps() async throws {
        let url = try gpxFile()
        defer { try? FileManager.default.removeItem(at: url) }

        let tracks = try await withThrowingTaskGroup(
            of: GPXImport.Track.self,
            returning: [GPXImport.Track].self
        ) { group in
            for _ in 0..<24 {
                group.addTask {
                    try GPXImport.load(from: url)
                }
            }
            var results: [GPXImport.Track] = []
            for try await track in group {
                results.append(track)
            }
            return results
        }

        #expect(tracks.count == 24)
        #expect(
            tracks.allSatisfy { track in
                track.startTime != nil
                    && track.route.allSatisfy { $0.timestamp != nil }
            }
        )
    }
}
