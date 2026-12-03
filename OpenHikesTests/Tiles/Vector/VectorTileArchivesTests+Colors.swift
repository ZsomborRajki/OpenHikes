//
//  VectorTileArchivesTests+Colors.swift
//  OpenHikesTests
//
//  The colors a launch draws the vector maps in (`VectorTileDrawing`),
//  kept with the archives as the language is: a launch in other colors
//  draws again what was drawn before it, and a record a build kept before
//  the colors were is read, and moves.
//

import Foundation
@testable import OpenHikes
import Testing

extension VectorTileArchivesTests {
    /// A tile's colors are as unknown to its key as its language, and a
    /// build can change them (`VectorTileDrawing`).
    @Test("a launch in other colors keeps the archives, and moves from the launch on")
    func otherColorsMove() throws {
        let (earlier, launch) = (Self.hoursAgo(5), Self.hoursAgo(1))
        let record = VectorTileArchives.Kept(
            manifest: newer, source: try source(of: newer), since: earlier, language: "en", drawing: "before"
        )
        let same = try #require(VectorTileArchives.start(
            bundled: bundled, kept: record, server: server, language: "en", at: launch, drawing: "before"
        ))
        let other = try #require(VectorTileArchives.start(
            bundled: bundled, kept: record, server: server, language: "en", at: launch, drawing: "after"
        ))

        #expect(same.since == earlier)
        #expect(other.manifest == newer && other.drawing == "after")
        #expect(other.since == launch)
    }

    /// A build before this one kept no colors, and drew in ones nobody can
    /// say, so the first launch of this one draws again what it drew.
    @Test("a record kept before the colors were kept is read, and moves at the launch")
    func recordWithoutColorsMoves() throws {
        let record = VectorTileArchives.Kept(
            manifest: newer, source: try source(of: newer), since: Self.hoursAgo(5), language: "en"
        )
        let encoded = try JSONEncoder().encode(record)
        var fields = try #require(try JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        fields["drawing"] = nil
        let kept = try JSONSerialization.data(withJSONObject: fields)
        let older = try JSONDecoder().decode(VectorTileArchives.Kept.self, from: kept)
        let launch = Self.hoursAgo(1)
        let start = try #require(
            VectorTileArchives.start(bundled: bundled, kept: older, server: server, language: "en", at: launch)
        )

        #expect(older.drawing == nil && older.manifest == newer)
        #expect(start.manifest == newer, "the archives are kept")
        #expect(start.since == launch)
    }

    @Test("a launch in other colors draws again what was drawn before it, and keeps them for the next")
    func otherColorsRedraw() async throws {
        try await withFile { file in
            _ = try launch(in: "en", at: Self.hoursAgo(4), keepingIn: file, drawing: "before")
            let after = try launch(in: "en", at: Self.hoursAgo(2), keepingIn: file, drawing: "after")
            #expect(after.redraws("osm/14/1/1", drawnAt: Self.hoursAgo(3)), "drawn in the colors before")
            #expect(!after.redraws("osm/14/1/1", drawnAt: Self.hoursAgo(1.5)), "drawn since")
            #expect(VectorTileArchives.Kept.read(from: file)?.drawing == "after")

            let again = try launch(in: "en", at: Self.hoursAgo(1), keepingIn: file, drawing: "after")
            #expect(!again.redraws("osm/14/1/1", drawnAt: Self.hoursAgo(1.5)), "the same colors move nothing")
            #expect(again.redraws("osm/14/1/1", drawnAt: Self.hoursAgo(3)), "and the move is kept")
        }
    }
}
