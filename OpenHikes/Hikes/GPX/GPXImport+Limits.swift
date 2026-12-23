//
//  GPXImport+Limits.swift
//  OpenHikes
//
//  What a picked file may cost, and why one did not become a hike.
//

import Foundation

nonisolated extension GPXImport {
    /// What one picked file is allowed to cost. A file that arrives through
    /// `Documents/Inbox` was chosen by somebody else and is read unattended.
    ///
    /// Two bounds on size, because neither implies the other: the bytes bound
    /// the single allocation `Data(contentsOf:)` makes, and the points the
    /// arrays the parse builds, which a terse file can fill from far fewer
    /// bytes. A parameter only so that a suite can reach them.
    struct Limits: Sendable, Equatable {
        var maximumFileSizeBytes: Int
        var maximumPointCount: Int
        /// How many hikes one file may become. One that holds more is refused
        /// as ``ImportFailure/tooLarge``.
        var maximumTrackCount = standardTrackCount

        /// Loose on purpose: refusing a real hike is worse than letting an
        /// absurd file through, because its hiker has no other way to get it
        /// in.
        ///
        /// A day at 1 Hz is about 20,000 points, 2 MB, or 6 MB with Garmin's or
        /// Strava's `<extensions>`. 32 MB is well above that and still fits
        /// what iOS lets a foreground app hold, and half a million points is
        /// about 140 hours.
        static let standard = Self(
            maximumFileSizeBytes: standardFileSizeBytes,
            maximumPointCount: standardPointCount
        )

        private static let standardFileSizeBytes = 32 * 1024 * 1024
        private static let standardPointCount = 500_000
        /// A fortnight's trek at a day to a track, three times over. Past this
        /// a file is an archive rather than a trip.
        static let standardTrackCount = 50
    }

    /// Why a file couldn't be turned into a hike. `CaseIterable` so that a
    /// suite can insist every case carries copy.
    enum ImportFailure: LocalizedError, CaseIterable, Equatable, Sendable {
        /// More than one track with usable points, and none of them chosen: the
        /// hiker cancelled ``GPXTrackChoice``, or the caller was
        /// ``load(from:limits:)``, which answers for exactly one. Tracks are
        /// never joined, which would invent a leg nobody travelled.
        case multipleTracks
        /// Parsed, but nothing in it carried a coordinate this app can project.
        /// Well-formed XML that is not GPX, such as an HTML page, arrives here
        /// too, and the copy allows for it.
        case noUsablePoints
        /// Past one of ``Limits``.
        case tooLarge
        /// One usable point, which has no length and nothing to draw. The
        /// import's policy: ``load(from:limits:)`` still returns such a track.
        case tooShort
        /// Not there, or not well-formed XML.
        case unreadable

        var errorDescription: String? {
            switch self {
            case .multipleTracks: String(localized: "This GPX file holds more than one track.")
            case .noUsablePoints: String(localized: "No track points were found in this file.")
            case .tooLarge: String(localized: "This GPX file is too large to import.")
            case .tooShort: String(localized: "This GPX file has only one track point.")
            case .unreadable: String(localized: "This file couldn’t be read.")
            }
        }

        var recoverySuggestion: String? {
            switch self {
            // Read only where a caller cannot ask,
            // ``HikeImport/hike(from:into:save:)``: cancelling the choice
            // raises no alert.
            case .multipleTracks: String(
                localized: "Each track imports as a hike of its own. Choose at least one to import the file."
            )
            case .noUsablePoints: String(
                localized: "It may not be a GPX file, or its points are missing coordinates or out of range."
            )
            // No number in the copy, because it has to be true of every bound.
            case .tooLarge: String(localized: "Try a smaller file, or one with fewer tracks.")
            case .tooShort: String(localized: "A hike needs at least two points to have a route.")
            case .unreadable: String(localized: "Check that it’s a .gpx file and isn’t damaged.")
            }
        }
    }
}
