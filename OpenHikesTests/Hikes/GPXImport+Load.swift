//
//  GPXImport+Load.swift
//  OpenHikesTests
//

import Foundation
@testable import OpenHikes
import Testing

nonisolated extension GPXImport {
    /// The one track of the file at `url`, for the suites whose files hold
    /// exactly one.
    static func load(from url: URL, limits: Limits = .standard) throws -> Track {
        let tracks = try loadAll(from: url, limits: limits).tracks
        return try #require(tracks.count == 1 ? tracks.first : nil, "the file holds \(tracks.count) tracks")
    }
}
