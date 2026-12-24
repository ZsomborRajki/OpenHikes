//
//  GPXCommentTests.swift
//  OpenHikesTests
//
//  `<cmt>`, the second of the two places GPX has for words. It stands in for a
//  `<desc>` that says nothing, for a place as for a track.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import Testing

@Suite("GPX comments")
struct GPXCommentTests {
    /// What a file wrote, and the one text the import keeps of it.
    nonisolated struct Words: Sendable {
        let written: String
        let kept: String
    }

    nonisolated private static let words = [
        Words(written: "<cmt>Open in summer</cmt>", kept: "Open in summer"),
        Words(written: "<cmt>Open in summer</cmt><desc> </desc>", kept: "Open in summer"),
        Words(written: "<cmt>#hut</cmt><desc>Open in summer</desc>", kept: "Open in summer"),
        Words(written: "<cmt>Open in summer</cmt><desc>Open in summer</desc>", kept: "Open in summer"),
        // Markup is kept as it stands, as a description's is.
        Words(written: "<desc><![CDATA[<b>Open</b>]]></desc>", kept: "<b>Open</b>"),
        Words(written: "<cmt><![CDATA[<b>Open</b>]]></cmt>", kept: "<b>Open</b>"),
    ]

    private static func file(waypoints: String = "", trackWords: String = "", pointWords: String = "") -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <gpx version="1.1" creator="SomeoneElse" xmlns="http://www.topografix.com/GPX/1/1">
        <metadata><desc>The file's own</desc></metadata>
        \(waypoints)
        <trk>\(trackWords)<trkseg>
        <trkpt lat="47.60" lon="12.98">\(pointWords)</trkpt>
        <trkpt lat="47.62" lon="12.98">\(pointWords)</trkpt>
        </trkseg></trk>
        </gpx>
        """
    }

    @Test("a place's note is its description, or else its comment", arguments: words)
    func aPlacesNote(words: Words) throws {
        let waypoint = #"<wpt lat="47.61" lon="12.98"><name>Hut</name>\#(words.written)</wpt>"#
        let track = try GPXImport.track(in: Self.file(waypoints: waypoint))

        #expect(track.places.map(\.note) == [words.kept])
    }

    @Test("a track's notes are its description, or else its comment, ahead of the file's", arguments: words)
    func aTracksNotes(words: Words) throws {
        #expect(try GPXImport.track(in: Self.file(trackWords: words.written)).trackDescription == words.kept)
    }

    @Test("a place's comment is bounded as its description is")
    func aLongCommentIsBounded() throws {
        let sent = String(repeating: "c", count: TextBound.notes.characters * 2)
        let waypoint = #"<wpt lat="47.61" lon="12.98"><cmt>\#(sent)</cmt></wpt>"#
        let track = try GPXImport.track(in: Self.file(waypoints: waypoint))

        #expect(track.places.map(\.note.count) == [TextBound.notes.characters])
    }

    /// A comment belongs to the element it is a child of, and to no other.
    @Test("only a waypoint's own comment is its note")
    func anothersCommentIsNotTheNote() throws {
        let track = try GPXImport.track(in: Self.file(
            waypoints: """
            <wpt lat="47.605" lon="12.98"><name>First</name><cmt>Its own</cmt></wpt>
            <wpt lat="47.610" lon="12.98"><name>Second</name>
            <extensions><cmt>The extension's</cmt></extensions></wpt>
            <rte><cmt>The route's</cmt><rtept lat="47.0" lon="12.0"><cmt>The route point's</cmt></rtept></rte>
            """,
            trackWords: "<cmt>The track's</cmt>",
            pointWords: "<cmt>The point's</cmt>"
        ))

        #expect(track.places.map(\.name) == ["First", "Second"])
        #expect(track.places.map(\.note) == ["Its own", ""])
        #expect(track.trackDescription == "The track's")
    }
}
