//
//  GPXMultiTrackLineTests.swift
//  OpenHikesTests
//
//  A track's line does not depend on what else is in its file.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import Testing

@Suite("GPX multi-track line")
struct GPXMultiTrackLineTests {
    /// `xml` written to a file of its own and read back as every track it
    /// holds, the file removed again.
    private func imported(_ xml: String) throws -> GPXImport.Contents {
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "multi-track-line-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "multi-track-line.gpx")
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
