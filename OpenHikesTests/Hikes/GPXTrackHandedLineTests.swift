//
//  GPXTrackHandedLineTests.swift
//  OpenHikesTests
//
//  A file of several tracks draws each one's line before the tracks exist,
//  to share its waypoints out along it, and hands that line to the track
//  rather than drawing it a second time (#1710). These hold the line a track
//  is handed to the one it would have drawn, pauses and all, and to being
//  that line rather than a copy of it.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import Testing

@Suite("GPX track handed its line")
struct GPXTrackHandedLineTests {
    /// A track of two segments, the second a pause away from the first.
    private static let segments: [[GPXImport.Point]] = [
        [point(47.0000, at: 0), point(47.0010, at: 60)],
        [point(47.1000, at: 3600), point(47.1010, at: 3660)],
    ]

    /// A fix on the twelfth meridian, `seconds` into a morning in June 2026.
    private static func point(_ latitude: Double, at seconds: TimeInterval) -> GPXImport.Point {
        GPXImport.Point(
            coordinate: CLLocationCoordinate2D(latitude: latitude, longitude: 12),
            elevation: 1000,
            time: Date(timeIntervalSince1970: 1_780_300_000 + seconds)
        )
    }

    private static func track(route: [RouteCoordinate] = []) -> GPXImport.Track {
        GPXImport.Track(
            name: nil,
            trackDescription: nil,
            author: nil,
            keywords: nil,
            startTime: nil,
            segments: segments,
            route: route
        )
    }

    /// `xml` written to a file of its own and read back as every track it
    /// holds, the file removed again.
    private func imported(_ xml: String) throws -> GPXImport.Contents {
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "handed-line-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "handed-line.gpx")
        try Data(xml.utf8).write(to: url)
        return try GPXImport.loadAll(from: url)
    }

    private func file(_ body: String) -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <gpx version="1.1" creator="OpenHikesTests" xmlns="http://www.topografix.com/GPX/1/1">
        \(body)
        </gpx>
        """
    }

    @Test("a track handed its line keeps that line, and measures it as one it drew")
    func keepsTheLineItIsHanded() {
        let line = GPXImport.Track.route(of: Self.segments)
        let handed = Self.track(route: line)
        let drawn = Self.track()

        #expect(handed.route == drawn.route)
        #expect(handed.route.map(\.boundary) == [nil, nil, .paused, nil])
        #expect(handed.distanceMeters == drawn.distanceMeters)
        #expect(handed.points.count == line.count)
        // The same storage, so the file's lines are held once. A buffer's
        // address is valid only inside the call that lends it, so the two are
        // compared inside both calls, never after either has returned.
        let sharesStorage = handed.route.withUnsafeBufferPointer { handedBuffer in
            line.withUnsafeBufferPointer { lineBuffer in handedBuffer.baseAddress == lineBuffer.baseAddress }
        }
        #expect(sharesStorage)
    }

    /// Each track of a file of several, given a place and a photograph to
    /// share out, comes back with the line it has alone in a file.
    @Test("each track of a file of several has the line it would have alone")
    func eachTrackHasItsOwnLine() throws {
        let paused = """
        <trk><name>Paused</name>
            <trkseg><trkpt lat="47.0000" lon="12.0000"/><trkpt lat="47.0010" lon="12.0000"/></trkseg>
            <trkseg><trkpt lat="47.1000" lon="12.0000"/><trkpt lat="47.1010" lon="12.0000"/></trkseg>
        </trk>
        """
        let elsewhere = """
        <trk><name>Elsewhere</name><trkseg>
            <trkpt lat="48.0000" lon="12.0000"/><trkpt lat="48.0010" lon="12.0000"/>
            <trkpt lat="48.0020" lon="12.0000"/>
        </trkseg></trk>
        """
        let waypoints = """
        <wpt lat="47.1005" lon="12.0000"><name>Hut</name></wpt>
        <wpt lat="48.0015" lon="12.0000"><time>2026-07-01T09:00:00Z</time><sym>Photo</sym></wpt>
        """

        let both = try imported(file(waypoints + paused + elsewhere))
        let alone = try [paused, elsewhere].flatMap { try imported(file($0)).tracks }

        try #require(both.tracks.count == 2 && alone.count == 2)
        #expect(both.tracks.map(\.route) == alone.map(\.route))
        #expect(both.tracks.map(\.distanceMeters) == alone.map(\.distanceMeters))
        #expect(both.tracks[0].route.map(\.boundary) == [nil, nil, .paused, nil])
        #expect(both.tracks.map(\.places.count) == [1, 0])
        #expect(both.tracks.map(\.photographs.count) == [0, 1])
        #expect(both.unplacedWaypoints == 0)
    }
}
