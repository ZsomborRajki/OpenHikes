//
//  GPXImport+Load.swift
//  OpenHikesTests
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import Testing

/// Runs `body` with `xml` in a file called `name`, in a folder of its own that
/// goes when `body` ends, whatever else was put in it included.
@discardableResult nonisolated func withGPXFile<Result>(
    _ xml: String,
    named name: String = "fixture",
    _ body: (URL) throws -> Result
) throws -> Result {
    let folder = gpxFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    return try body(try writeGPX(xml, named: name, in: folder))
}

@discardableResult nonisolated func withGPXFile<Result>(
    _ xml: String,
    named name: String = "fixture",
    _ body: (URL) async throws -> Result
) async throws -> Result {
    let folder = gpxFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    return try await body(try writeGPX(xml, named: name, in: folder))
}

nonisolated private func gpxFolder() -> URL {
    FileManager.default.temporaryDirectory
        .appending(path: "gpx-\(UUID().uuidString)", directoryHint: .isDirectory)
}

nonisolated private func writeGPX(_ xml: String, named name: String, in folder: URL) throws -> URL {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let url = folder.appending(path: "\(name).gpx")
    try Data(xml.utf8).write(to: url)
    return url
}

nonisolated extension GPXImport {
    /// The one track of the file at `url`, for the suites whose files hold
    /// exactly one.
    static func load(from url: URL, limits: Limits = .standard) throws -> Track {
        let tracks = try loadAll(from: url, limits: limits).tracks
        return try #require(tracks.count == 1 ? tracks.first : nil, "the file holds \(tracks.count) tracks")
    }

    /// `xml` read from a file, the way a picked document is.
    static func contents(in xml: String) throws -> Contents {
        try withGPXFile(xml) { try loadAll(from: $0) }
    }

    /// The one track of `xml`, read as ``contents(in:)`` reads it.
    static func track(in xml: String) throws -> Track {
        try withGPXFile(xml) { try load(from: $0) }
    }

    /// `track` as the export writes it and the import reads it. The import was
    /// written against other people's files, so its agreeing with the export
    /// says more than the export's own strings would.
    static func track(reimporting track: GPXExport.Track) throws -> Track {
        try self.track(in: #require(String(bytes: GPXExport.data(for: track), encoding: .utf8)))
    }
}

nonisolated extension GPXImport.Track {
    var places: [TrailPlace] { numberedPlaces.map(\.element) }
}
