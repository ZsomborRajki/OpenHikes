//
//  GPXImport+FileWords.swift
//  OpenHikes
//
//  What a GPX file says of itself, rather than of a track in it.
//

import Foundation

nonisolated extension GPXImport {
    struct FileWords {
        var name, description, author, keywords: String?
        var time: Date?

        /// Files `value` under the GPX element it was in. `<author>` is the
        /// caller's, because the two versions of GPX write it differently.
        mutating func read(_ value: String, for element: String, times: TimeReader) {
            switch element {
            case "name": name = value
            case "desc": description = value
            case "keywords": keywords = value
            case "time": time = times.date(from: value)
            default: break
            }
        }
    }

    /// A file's words from the two places GPX has put them.
    struct FileWordSources {
        /// Under `<metadata>`, as GPX 1.1 has them.
        var metadata = FileWords()
        /// Directly under `<gpx>`, as GPX 1.0 has them.
        var root = FileWords()
        var hasMetadata = false

        /// A file with a `<metadata>` is read from it alone, whichever of the
        /// two comes first and whatever it leaves out, so words GPX 1.1 has
        /// no place for never fill in for the file's own.
        var chosen: FileWords { hasMetadata ? metadata : root }
    }
}
