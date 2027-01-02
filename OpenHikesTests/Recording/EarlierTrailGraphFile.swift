//
//  EarlierTrailGraphFile.swift
//  OpenHikesTests
//

import Foundation
@testable import OpenHikes

/// A region's file as builds up to 1.8.1 wrote it, for a suite to leave on
/// disk. Its names are that format's, written out again.
nonisolated struct EarlierTrailGraphFile: Encodable {
    let fetchedAt: Date
    let graph: TrailGraph
    /// `nil` before formats were counted.
    var format: Int? = 2
    var downloadArrival: Date?

    /// Writes it as JSON, in place of `url`, with `padding` bytes of blanks
    /// after it, which JSON allows.
    func write(to url: URL, padding: Int = 0) throws {
        var bytes = try JSONEncoder().encode(self)
        bytes.append(Data(repeating: UInt8(ascii: " "), count: padding))
        try bytes.write(to: url)
    }
}
