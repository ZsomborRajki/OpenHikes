//
//  PhotoMetadataStamp.swift
//  OpenHikes
//
//  Writing what the app knows about a photograph into the photograph.
//
//  Two copies leaving the app need this:
//
//  - A capture filed into the photo library (``PhotoLibraryWriter``). It is
//    encoded from a `UIImage`, which carries no EXIF. The asset's own date and
//    location are what Photos indexes, but an export or an AirDrop carries the
//    file alone, so the bytes get both too.
//  - A Wikimedia Commons photograph, whose license asks for its credit wherever
//    the picture goes — see ``credited(_:with:)``.
//
//  It copies and never re-encodes. `CGImageDestinationAddImageFromSource` with
//  a properties dictionary looks like a copy and compresses again: on a small
//  JPEG it moved decoded pixels by up to 6 levels.
//  `CGImageDestinationCopyImageSource` copies the scan, and takes its metadata
//  only as a `CGImageMetadata`, which is why this file is written in those.
//

import CoreGraphics
import CoreLocation
import Foundation
import ImageIO
import OpenHikesData
import os

nonisolated enum PhotoMetadataStamp {
    private static let logger = Logger(
        subsystem: "OpenHikes",
        category: "PhotoMetadata"
    )

    /// `data` with EXIF capture times, and a GPS block when there is a place to
    /// record, or `nil` when ImageIO cannot rewrite the bytes.
    ///
    /// - Parameters:
    ///   - coordinate: `nil` for a photograph the app has no position for. The
    ///     date is still written.
    ///   - timeZone: The zone the capture time is written in, and whose offset is
    ///     written beside it.
    static func stamped(
        _ data: Data,
        capturedAt: Date,
        coordinate: CLLocationCoordinate2D?,
        timeZone: TimeZone = .current
    ) -> Data? {
        copy(data) { source in
            metadata(mergedInto: source, capturedAt: capturedAt, coordinate: coordinate, timeZone: timeZone)
        }
    }

    /// `data` carrying the credit a Commons copy is owed, or `nil` for a copy
    /// that would leave without it.
    ///
    /// Written as the copyright notice, TIFF `Copyright` and `dc:rights` in
    /// XMP, because every container the store holds keeps it: JPEG, PNG and
    /// HEIC all read it back, where a PNG drops IPTC. The notice carries all
    /// the license asks for. The author, the source page and the license go
    /// into fields of their own too.
    ///
    /// It overwrites what the photograph said there: a camera's *all rights
    /// reserved* would contradict the license on the Commons page. The notice
    /// is read back before the copy counts as credited, because a PNG that
    /// already has one keeps it whatever is written.
    static func credited(_ data: Data, with credit: CommonsPhotoCredit) -> Data? {
        let notice = credit.notice
        var complete = true
        // HEIC's merge can keep the old EXIF copyright ahead of the new XMP
        // rights. Start with all the source's tags, then replace that metadata.
        let rewritten = copy(data, mergingMetadata: false) { source in
            let metadata = mutableMetadata(of: source)
            complete = credit.author.map { setCreator($0, in: metadata) } ?? true
            complete = complete && CGImageMetadataSetValueWithPath(
                metadata,
                nil,
                "\(kCGImageMetadataPrefixDublinCore):rights[x-default]" as CFString,
                notice as CFString
            )
            complete = complete && setting(
                kCGImagePropertyIPTCDictionary,
                kCGImagePropertyIPTCSource,
                credit.license.sourceURL.absoluteString as CFString,
                in: metadata
            )
            if let url = credit.license.url {
                complete = complete && CGImageMetadataSetValueWithPath(
                    metadata,
                    nil,
                    "\(kCGImageMetadataPrefixXMPRights):WebStatement" as CFString,
                    url.absoluteString as CFString
                )
            }
            return metadata
        }
        guard complete, let rewritten, copyright(of: rewritten) == notice else {
            logger.error("Could not write a Commons credit into an image.")
            return nil
        }
        return rewritten
    }

    /// The copyright notice a reader of `data` sees.
    private static func copyright(of data: Data) -> String? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
        else { return nil }
        return tiff[kCGImagePropertyTIFFCopyright] as? String
    }

    /// `data` copied with `metadata(source)` merged into it, or in place of its
    /// own when `mergingMetadata` is `false`, without touching the pixels. See
    /// this file's header for why it is this API.
    private static func copy(
        _ data: Data,
        mergingMetadata: Bool = true,
        adding metadata: (CGImageSource) -> CGMutableImageMetadata
    ) -> Data? {
        assertOffMainThread("Image metadata rewriting must stay off the main thread")
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let type = CGImageSourceGetType(source),
              CGImageSourceGetCount(source) > 0
        else {
            logger.error("Refused to stamp bytes that are not a readable image.")
            return nil
        }

        // swiftlint:disable:next legacy_objc_type
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            output,
            type,
            1,
            nil
        ) else { return nil }

        var failure: Unmanaged<CFError>?
        let copied = CGImageDestinationCopyImageSource(
            destination,
            source,
            [
                kCGImageDestinationMetadata: metadata(source),
                // Merged for a capture. A credit replaces a full copy of the
                // metadata, so an old copyright cannot win the merge.
                kCGImageDestinationMergeMetadata: mergingMetadata,
            ] as CFDictionary,
            &failure
        )
        guard copied else {
            let error = failure?.takeRetainedValue()
            logger.error(
                "Could not stamp an image: \(error?.localizedDescription ?? "unknown", privacy: .public)"
            )
            return nil
        }
        return output as Data
    }

    // MARK: - The metadata

    /// The source's own metadata with the capture's time and place written into
    /// it, through the `kCGImageProperty…` constants, which ImageIO maps to the
    /// XMP paths it reads back as EXIF and GPS.
    private static func metadata(
        mergedInto source: CGImageSource,
        capturedAt: Date,
        coordinate: CLLocationCoordinate2D?,
        timeZone: TimeZone
    ) -> CGMutableImageMetadata {
        let metadata = mutableMetadata(of: source)

        // An EXIF timestamp is a local wall clock that cannot name its zone, so
        // each has its UTC offset in a tag of its own. Both come from one zone,
        // or a reader elsewhere is told the wrong moment.
        let local = timestamp(of: capturedAt, in: timeZone)
        let offset = utcOffset(of: timeZone, at: capturedAt) as CFString
        set(kCGImagePropertyExifDateTimeOriginal, to: local, in: metadata)
        set(kCGImagePropertyExifDictionary, kCGImagePropertyExifOffsetTimeOriginal, offset, in: metadata)
        set(kCGImagePropertyExifDateTimeDigitized, to: local, in: metadata)
        set(kCGImagePropertyExifDictionary, kCGImagePropertyExifOffsetTimeDigitized, offset, in: metadata)

        guard let coordinate, CLLocationCoordinate2DIsValid(coordinate) else {
            return metadata
        }
        // Unsigned magnitudes with a hemisphere reference beside them, the only
        // form EXIF has.
        set(
            kCGImagePropertyGPSDictionary,
            kCGImagePropertyGPSLatitude,
            abs(coordinate.latitude) as CFNumber,
            in: metadata
        )
        set(
            kCGImagePropertyGPSDictionary,
            kCGImagePropertyGPSLatitudeRef,
            (coordinate.latitude < 0 ? "S" : "N") as CFString,
            in: metadata
        )
        set(
            kCGImagePropertyGPSDictionary,
            kCGImagePropertyGPSLongitude,
            abs(coordinate.longitude) as CFNumber,
            in: metadata
        )
        set(
            kCGImagePropertyGPSDictionary,
            kCGImagePropertyGPSLongitudeRef,
            (coordinate.longitude < 0 ? "W" : "E") as CFString,
            in: metadata
        )
        // The GPS block's own clock is UTC by specification. One tag holds its
        // date and time together: set apart through the image-property
        // constants, the second replaces the first.
        if !CGImageMetadataSetValueWithPath(
            metadata,
            nil,
            "\(kCGImageMetadataPrefixExif):GPSTimeStamp" as CFString,
            capturedAt.formatted(.iso8601) as CFString
        ) {
            logger.error("Could not set the GPS time on an image.")
        }
        return metadata
    }

    private static func set(
        _ property: CFString,
        to timestamp: (date: String, time: String),
        in metadata: CGMutableImageMetadata
    ) {
        set(
            kCGImagePropertyExifDictionary,
            property,
            "\(timestamp.date) \(timestamp.time)" as CFString,
            in: metadata
        )
    }

    /// A failure is logged and the save goes on: a photograph with one field
    /// missing is better than one that never arrives.
    private static func set(
        _ dictionary: CFString,
        _ property: CFString,
        _ value: CFTypeRef,
        in metadata: CGMutableImageMetadata
    ) {
        _ = setting(dictionary, property, value, in: metadata)
    }

    /// ``set(_:_:_:in:)`` for a credit, which is not one with a field missing.
    private static func setting(
        _ dictionary: CFString,
        _ property: CFString,
        _ value: CFTypeRef,
        in metadata: CGMutableImageMetadata
    ) -> Bool {
        guard CGImageMetadataSetValueMatchingImageProperty(
            metadata,
            dictionary,
            property,
            value
        ) else {
            logger.error(
                "Could not set \(property as String, privacy: .public) on an image."
            )
            return false
        }
        return true
    }

    /// The source's own metadata, as a copy this can write into.
    private static func mutableMetadata(of source: CGImageSource) -> CGMutableImageMetadata {
        CGImageSourceCopyMetadataAtIndex(source, 0, nil)
            .flatMap { CGImageMetadataCreateMutableCopy($0) }
            ?? CGImageMetadataCreateMutable()
    }

    /// `dc:creator`, which XMP keeps as an ordered list of names. Set as a tag,
    /// because TIFF `Artist` writes a plain string that no container reads
    /// back.
    private static func setCreator(_ author: String, in metadata: CGMutableImageMetadata) -> Bool {
        guard let name = CGImageMetadataTagCreate(
            kCGImageMetadataNamespaceDublinCore,
            kCGImageMetadataPrefixDublinCore,
            "creator" as CFString,
            .string,
            author as CFString
        ), let list = CGImageMetadataTagCreate(
            kCGImageMetadataNamespaceDublinCore,
            kCGImageMetadataPrefixDublinCore,
            "creator" as CFString,
            .arrayOrdered,
            [name] as CFArray
        ) else { return false }
        return CGImageMetadataSetTagWithPath(
            metadata,
            nil,
            "\(kCGImageMetadataPrefixDublinCore):creator" as CFString,
            list
        )
    }

    /// `yyyy:MM:dd` and `HH:mm:ss` in `timeZone`, the two halves of an EXIF
    /// timestamp. Verbatim and POSIX, because other software reads it: a
    /// localized rendering would write Arabic-Indic digits on an Arabic device.
    private static func timestamp(of date: Date, in timeZone: TimeZone) -> (date: String, time: String) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        func rendered(_ format: Date.FormatString) -> String {
            date.formatted(
                Date.VerbatimFormatStyle(
                    format: format,
                    locale: Locale(identifier: "en_US_POSIX"),
                    timeZone: timeZone,
                    calendar: calendar
                )
            )
        }
        return (
            rendered("\(year: .padded(4)):\(month: .twoDigits):\(day: .twoDigits)"),
            rendered("""
            \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\
            \(minute: .twoDigits):\(second: .twoDigits)
            """)
        )
    }

    /// `±HH:MM`, the one spelling EXIF has for an offset. Formatted with no
    /// locale, so the digits are ASCII.
    private static func utcOffset(of timeZone: TimeZone, at date: Date) -> String {
        let minutes = timeZone.secondsFromGMT(for: date) / 60
        let (hours, remainder) = abs(minutes).quotientAndRemainder(dividingBy: 60)
        return String(format: "%@%02d:%02d", minutes < 0 ? "-" : "+", hours, remainder)
    }
}
