//
//  VectorTileArchivesTests+Record.swift
//  OpenHikesTests
//
//  The record a device keeps on disk, held to one an installed build wrote.
//

import Foundation
@testable import OpenHikes
import Testing

extension VectorTileArchivesTests {
    /// As a 1.8 build wrote it. A change that no longer reads this has
    /// every installed device draw all its saved tiles again.
    private static let installedRecord = """
    {
        "drawing": "a-drawing",
        "language": "en",
        "manifest": {
            "basemaps": [{ "maximumZoom": 15, "name": "planet-b", "schema": 4 }],
            "extras": [{ "generation": 1, "minimumZoom": 14, "name": "extras-b" }],
            "revision": 2,
            "version": 1
        },
        "since": 800000000.25,
        "source": {
            "archiveURL": "https://tiles.example.invalid/planet-b",
            "extras": { "archiveURL": "https://tiles.example.invalid/extras-b", "minimumZ": 14 },
            "maximumZ": 15
        }
    }
    """

    /// `json` with its keys in one order, which an encoder does not promise.
    private static func ordered(_ json: Data) throws -> String {
        let value = try JSONSerialization.jsonObject(with: json)
        let sorted = try JSONSerialization.data(withJSONObject: value, options: .sortedKeys)
        return try #require(String(bytes: sorted, encoding: .utf8))
    }

    @Test("the record an installed build kept is read, moves nothing, and is written the same")
    func installedRecordIsKept() async throws {
        try await withFile { file in
            let installed = Data(Self.installedRecord.utf8)
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try installed.write(to: file)
            let kept = try #require(VectorTileArchives.Kept.read(from: file)).manifest
            let since = Date(timeIntervalSinceReferenceDate: 800_000_000.25)

            let archives = try launch(in: "en", at: .now, keepingIn: file, drawing: "a-drawing")

            #expect(archives.source(for: "osm") == (try source(of: newer)))
            #expect(archives.redraws("osm/14/1/1", drawnAt: since - 1))
            #expect(!archives.redraws("osm/14/1/1", drawnAt: since + 1))
            #expect(try Data(contentsOf: file) == installed, "nothing to write")

            try FileManager.default.removeItem(at: file)
            _ = try #require(VectorTileArchives(
                providerIDs: ["osm"],
                bundled: kept,
                manifests: nil,
                file: file,
                language: "en",
                drawing: "a-drawing",
                server: server,
                launchedAt: since
            ))
            #expect(try Self.ordered(Data(contentsOf: file)) == Self.ordered(installed))
        }
    }
}
