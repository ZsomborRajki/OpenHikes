//
//  CameraCaptureMetadata.swift
//  OpenHikes
//
//  When the shutter fired, read out of the metadata the camera reports beside
//  the frame. The delegate callback comes later, because the camera shows the
//  shot for review first, and a photo dated by it would be pinned that much
//  further along the walk.
//
//  Parsed by hand, because a calendar turns EXIF's all-zero placeholder, or an
//  impossible day, into a real date, and an invented capture time is worse than
//  none. ``PhotoCaptureDate`` checks the fields.
//

import Algorithms
import Foundation
import ImageIO

nonisolated enum CameraCaptureMetadata {
    /// In the order they are believed. `DateTimeOriginal` is the shutter, and
    /// the other two are still closer to it than the tap on *Use Photo*.
    ///
    /// `String`, because a `CFString` is not `Sendable`.
    private static let sources: [(dictionary: String, key: String)] = [
        (
            kCGImagePropertyExifDictionary as String,
            kCGImagePropertyExifDateTimeOriginal as String
        ),
        (
            kCGImagePropertyExifDictionary as String,
            kCGImagePropertyExifDateTimeDigitized as String
        ),
        (
            kCGImagePropertyTIFFDictionary as String,
            kCGImagePropertyTIFFDateTime as String
        ),
    ]

    /// - Parameter timeZone: The zone the reading is in: this device's, for a
    ///   frame it has just taken. A caller with a file from elsewhere reads
    ///   `OffsetTimeOriginal` itself, as ``PickedPhotoMetadata`` does.
    static func capturedAt(
        in properties: [String: Any],
        timeZone: TimeZone = .current
    ) -> Date? {
        sources.firstNonNil { source in
            guard let nested = properties[source.dictionary] as? [String: Any],
                  let text = nested[source.key] as? String
            else { return nil }
            return date(from: text, in: timeZone)
        }
    }

    /// `yyyy:MM:dd HH:mm:ss` — the only shape EXIF has for a time.
    private static func date(from text: String, in timeZone: TimeZone) -> Date? {
        let halves = text.split(separator: " ")
        guard halves.count == 2,
              let day = halves[0].wholeMatch(of: #/([0-9]{4}):([0-9]{2}):([0-9]{2})/#),
              let clock = halves[1].wholeMatch(of: #/([0-9]{2}):([0-9]{2}):([0-9]{2})/#)
        else { return nil }
        return PhotoCaptureDate.date(
            from: DateComponents(
                year: Int(day.1),
                month: Int(day.2),
                day: Int(day.3),
                hour: Int(clock.1),
                minute: Int(clock.2),
                second: Int(clock.3)
            ),
            in: timeZone
        )
    }
}
