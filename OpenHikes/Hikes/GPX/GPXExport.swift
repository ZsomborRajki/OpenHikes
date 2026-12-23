//
//  GPXExport.swift
//  OpenHikes
//
//  Writes a hike as GPX 1.1, the other half of ``GPXImport``.
//

import CoreLocation
import CoreTransferable
import Foundation
import OpenHikesData
import OpenHikesShared
import UniformTypeIdentifiers

nonisolated enum GPXExport {
    /// What the serializer needs, copied off the main actor's `Hike` into a
    /// `Sendable` value, because the share sheet calls the exporter on whatever
    /// executor it likes.
    struct Track: Sendable, Equatable {
        var name: String
        var trackDescription: String?
        var author: String?
        var keywords: String?
        var date: Date
        var route: [RouteCoordinate]
        /// The hike's anchored photographs, in its own order. See
        /// ``Photograph``.
        var photographs: [Photograph] = []
        /// The places marked along the trail, in along-route order.
        var places: [TrailPlace] = []
    }

    /// One photograph's place and moment.
    ///
    /// **The file name is present only when the file is.** A relative `href` is
    /// a promise about something beside the `.gpx`, which ``HikeArchive`` keeps
    /// and the plain export cannot, so there ``linkHref`` is `nil`.
    ///
    /// **A Commons copy's credit is written in both**, because its waypoint is
    /// the one place in the file that speaks of the picture.
    struct Photograph: Sendable, Equatable {
        var coordinate: RouteCoordinate
        var capturedAt: Date
        /// Where the photograph is, relative to the `.gpx`, e.g.
        /// `Photos/photo-1.jpeg`. `nil` when the reader cannot reach it.
        var linkHref: String?
        /// Who took a Wikimedia Commons copy and under what licence, written as
        /// the waypoint's `<desc>` with a second `<link>` to its page on
        /// Commons. `nil` for every other photograph.
        var credit: CommonsPhotoCredit?

        init(
            coordinate: RouteCoordinate,
            capturedAt: Date,
            linkHref: String? = nil,
            credit: CommonsPhotoCredit? = nil
        ) {
            self.coordinate = coordinate
            self.capturedAt = capturedAt
            self.linkHref = linkHref
            self.credit = credit
        }
    }

    static let creator = "OpenHikes"

    private static let namespace = "http://www.topografix.com/GPX/1/1"
    private static let schemaNamespace = "http://www.w3.org/2001/XMLSchema-instance"
    private static let schemaLocation =
        "http://www.topografix.com/GPX/1/1 http://www.topografix.com/GPX/1/1/gpx.xsd"

    /// Seven decimals is ~1.1 cm at the equator, finer than any consumer GPS
    /// resolves. Fixed-point, because `Double`'s own description turns to
    /// scientific notation near zero, which `xsd:decimal` cannot express.
    ///
    /// `.grouping(.never)` and the POSIX locale are load-bearing: the user's
    /// thousands separator or decimal comma would make the file invalid. A
    /// `FormatStyle` rather than `String(format:)`, which re-parses its format
    /// three times per track point.
    private static let coordinateStyle = FloatingPointFormatStyle<Double>()
        .precision(.fractionLength(7))
        .grouping(.never)
        .locale(Locale(identifier: "en_US_POSIX"))
    /// Every `lon` in the file, track point, photograph and place alike.
    ///
    /// GPX 1.1's `longitudeType` runs from −180 inclusive to +180
    /// **exclusive**, so the antimeridian is only ever `-180.0000000`, and a
    /// schema-validating reader refuses the other spelling. Two positions reach
    /// it: a fix exactly on +180, and one just short of it that seven places
    /// round up.
    ///
    /// **The style does the only rounding**, as for every latitude. Rounding
    /// the `Double` by hand first moves the last place of ordinary longitudes.
    /// So a position outside the range is moved a whole turn, and the one
    /// written value the range forbids is respelled.
    static func formattedLongitude(_ degrees: Double) -> String {
        let inRange = switch degrees {
        case 180...: degrees - 360
        case ..<(-180): degrees + 360
        default: degrees
        }
        let written = inRange.formatted(coordinateStyle)
        return written == eastAntimeridian ? westAntimeridian : written
    }

    /// +180 as ``coordinateStyle`` writes it, and the same meridian as GPX 1.1
    /// accepts it.
    private static let eastAntimeridian = 180.0.formatted(coordinateStyle)
    private static let westAntimeridian = (-180.0).formatted(coordinateStyle)

    /// Centimetres.
    private static let elevationStyle = FloatingPointFormatStyle<Double>()
        .precision(.fractionLength(2))
        .grouping(.never)
        .locale(Locale(identifier: "en_US_POSIX"))

    /// Fractional seconds, because a recording's fixes do not land on whole
    /// seconds and ``GPXImport`` reads them back.
    private static let timeStyle = Date.ISO8601FormatStyle(includingFractionalSeconds: true)

    /// Local time, not UTC: the file name should say the day the hiker
    /// remembers walking.
    private static let fileDateStyle = Date.ISO8601FormatStyle(
        dateSeparator: .dash,
        timeZone: .autoupdatingCurrent
    )
    .year()
    .month()
    .day()

    /// Rough cost of the markup below, so that a long route does not re-grow
    /// the string dozens of times.
    private static let bytesPerPoint = 96
    private static let preambleBytes = 512
    private static let bytesPerPhotograph = 160

    /// What a photo waypoint is called in a reader that lists it. ``GPXImport``
    /// reads it back as a photograph's label.
    static let photographName = String(localized: "Photo")
    /// The name readers conventionally map to a camera, and what ``GPXImport``
    /// knows a photograph by.
    static let photographSymbol = "Photo"

    private static let bytesPerPlace = 220

    /// The GPX 1.1 document for `track`. No off-main assertion here, because
    /// suites call it directly: ``writeTemporaryFile(for:)`` carries it.
    static func xml(for track: Track) -> String {
        var xml = ""
        xml.reserveCapacity(
            preambleBytes
                + track.route.count * bytesPerPoint
                + track.photographs.count * bytesPerPhotograph
                + track.places.count * bytesPerPlace
        )
        xml += "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
        xml += "<gpx version=\"1.1\" creator=\"\(escaped(creator))\""
        xml += " xmlns=\"\(namespace)\""
        xml += " xmlns:xsi=\"\(schemaNamespace)\""
        xml += " xsi:schemaLocation=\"\(schemaLocation)\">\n"
        appendMetadata(of: track, to: &xml)
        appendPhotographs(track, to: &xml)
        appendPlaces(track, to: &xml)
        appendTrack(track, to: &xml)
        xml += "</gpx>\n"
        return xml
    }

    static func data(for track: Track) -> Data {
        Data(xml(for: track).utf8)
    }
}

// MARK: - Document body

nonisolated private extension GPXExport {
    /// GPX 1.1 fixes the order of children, and a schema-validating reader
    /// rejects the file over any other:
    ///
    /// - `<gpx>`: metadata, `wpt`s, `rte`s, `trk`s
    /// - `<metadata>`: name, desc, author, copyright, link, time, keywords
    /// - `<wpt>`: ele, time, name, cmt, desc, src, link, sym, type
    /// - `<trk>`: name, desc, then its `trkseg`s
    static func appendMetadata(of track: Track, to xml: inout String) {
        xml += "  <metadata>\n"
        xml += "    <name>\(escaped(track.name))</name>\n"
        if let trackDescription = track.trackDescription {
            xml += "    <desc>\(escaped(trackDescription))</desc>\n"
        }
        if let author = track.author {
            xml += "    <author>\n"
            xml += "      <name>\(escaped(author))</name>\n"
            xml += "    </author>\n"
        }
        xml += "    <time>\(timeStyle.format(track.date))</time>\n"
        if let keywords = track.keywords {
            xml += "    <keywords>\(escaped(keywords))</keywords>\n"
        }
        xml += "  </metadata>\n"
    }

    /// A `<wpt>` for every photograph that has a place on the trail. One
    /// without is left out by ``Track/init(hike:)``, since `lat` and `lon` are
    /// required attributes.
    ///
    /// A Commons copy's page is a second `<link>` after the file's own: `link`
    /// may repeat, and a reader that follows the first finds the picture.
    static func appendPhotographs(_ track: Track, to xml: inout String) {
        for photograph in track.photographs {
            let latitude = photograph.coordinate.latitude.formatted(coordinateStyle)
            let longitude = formattedLongitude(photograph.coordinate.longitude)
            xml += "  <wpt lat=\"\(latitude)\" lon=\"\(longitude)\">\n"
            // `inf` and `nan` are not `xsd:decimal`: see
            // ``appendPoint(_:to:)``.
            if let elevation = photograph.coordinate.elevation, elevation.isFinite {
                xml += "    <ele>\(elevation.formatted(elevationStyle))</ele>\n"
            }
            xml += "    <time>\(timeStyle.format(photograph.capturedAt))</time>\n"
            xml += "    <name>\(escaped(photographName))</name>\n"
            if let credit = photograph.credit {
                xml += "    <desc>\(escaped(credit.line))</desc>\n"
            }
            if let href = photograph.linkHref {
                xml += "    <link href=\"\(escaped(href))\"/>\n"
            }
            if let source = photograph.credit?.license.sourceURL {
                xml += "    <link href=\"\(escaped(source.absoluteString))\"/>\n"
            }
            xml += "    <sym>\(escaped(photographSymbol))</sym>\n"
            xml += "  </wpt>\n"
        }
    }

    /// A `<wpt>` for every marked place, told apart from a photograph's by its
    /// `<sym>`. See ``GPXImport/place(_:)`` for the other end.
    ///
    /// **A place always has a `<name>`**, ``TrailPlace/displayName`` where the
    /// hiker gave none, so that it is not a nameless dot in somebody else's
    /// reader.
    ///
    /// No `<time>`: when a place was *marked* is a fact about the planning, and
    /// a reader would take it for a visit. It is also how the importer tells a
    /// place the hiker called *Photo* from a photograph
    /// (``GPXImport/isPhotograph(symbol:name:isTimed:photographName:)``).
    static func appendPlaces(_ track: Track, to xml: inout String) {
        for place in track.places {
            let latitude = place.latitude.formatted(coordinateStyle)
            let longitude = formattedLongitude(place.longitude)
            xml += "  <wpt lat=\"\(latitude)\" lon=\"\(longitude)\">\n"
            xml += "    <name>\(escaped(place.displayName))</name>\n"
            // `<desc>` rather than `<cmt>`: a note here says what is there, and
            // readers show the description.
            if !place.note.isEmpty {
                xml += "    <desc>\(escaped(place.note))</desc>\n"
            }
            // The page of the OpenStreetMap element a place came from, which is
            // how an import knows the place is OpenStreetMap's and not the
            // hiker's own.
            if let url = place.osm?.url {
                xml += "    <link href=\"\(escaped(url.absoluteString))\"/>\n"
            }
            // An unstated symbol is a real answer (``TrailPlace``), and
            // `<sym></sym>` would claim a symbol nobody has.
            if let symbol = place.symbol {
                xml += "    <sym>\(escaped(symbol.rawValue))</sym>\n"
            }
            xml += "  </wpt>\n"
        }
    }

    static func appendTrack(_ track: Track, to xml: inout String) {
        xml += "  <trk>\n"
        xml += "    <name>\(escaped(track.name))</name>\n"
        if let trackDescription = track.trackDescription {
            xml += "    <desc>\(escaped(trackDescription))</desc>\n"
        }
        xml += "    <trkseg>\n"
        // A break between segments is GPX's own way of saying the recording
        // stopped and started again, and ``GPXImport`` reads it back as a pause
        // (``RouteBoundary``). So one segment per piece of the route cut at its
        // pauses (``TrailRuns/pieces``), a lone fix between two pauses
        // included.
        for piece in track.route.trailRuns.pieces {
            if piece.lowerBound > 0 {
                xml += "    </trkseg>\n"
                xml += "    <trkseg>\n"
            }
            for point in track.route[piece] {
                appendPoint(point, to: &xml)
            }
        }
        xml += "    </trkseg>\n"
        xml += "  </trk>\n"
    }

    /// A point with neither elevation nor a timestamp closes on its own tag,
    /// which saves most of the file on a planner's route.
    static func appendPoint(_ point: RouteCoordinate, to xml: inout String) {
        let latitude = point.latitude.formatted(coordinateStyle)
        let longitude = formattedLongitude(point.longitude)
        let attributes = "lat=\"\(latitude)\" lon=\"\(longitude)\""
        // `inf` and `nan` are not `xsd:decimal`, and a strict reader refuses
        // the whole file over one. A route stored or synced without
        // ``PlausibleElevation``'s check can still hold them.
        let elevation = point.elevation.flatMap { $0.isFinite ? $0 : nil }
        guard elevation != nil || point.timestamp != nil else {
            xml += "      <trkpt \(attributes)/>\n"
            return
        }
        xml += "      <trkpt \(attributes)>\n"
        if let elevation {
            xml += "        <ele>\(elevation.formatted(elevationStyle))</ele>\n"
        }
        if let timestamp = point.timestamp {
            xml += "        <time>\(timeStyle.format(timestamp))</time>\n"
        }
        xml += "      </trkpt>\n"
    }
}

// MARK: - Escaping

nonisolated extension GPXExport {
    /// The only control characters XML 1.0 can carry. No parser reads the
    /// others back, even as numeric references, so they are dropped.
    private static let literalControlScalars: Set<UInt32> = [0x9, 0xA, 0xD]
    private static let firstTextScalar: UInt32 = 0x20
    /// U+FFFE and U+FFFF, which XML's `Char` production also excludes. The rest
    /// of what it rules out a Swift `Unicode.Scalar` cannot hold.
    private static let bmpNonCharacter: UInt32 = 0xFFFE
    private static let bmpSentinel: UInt32 = 0xFFFF

    /// Escapes text for either element content or an attribute value.
    static func escaped(_ text: String) -> String {
        var escaped = ""
        escaped.reserveCapacity(text.unicodeScalars.count)
        for scalar in text.unicodeScalars {
            switch scalar {
            case "&": escaped += "&amp;"
            case "<": escaped += "&lt;"
            case ">": escaped += "&gt;"
            case "\"": escaped += "&quot;"
            case "'": escaped += "&apos;"
            default:
                guard isRepresentable(scalar) else { continue }
                escaped.unicodeScalars.append(scalar)
            }
        }
        return escaped
    }

    private static func isRepresentable(_ scalar: Unicode.Scalar) -> Bool {
        if scalar.value < firstTextScalar { return literalControlScalars.contains(scalar.value) }
        return scalar.value != bmpNonCharacter && scalar.value != bmpSentinel
    }
}

// MARK: - File naming

nonisolated extension GPXExport {
    /// Used when nothing of a hike's name is left.
    private static let fallbackFileStem = String(localized: "Hike")
    private static let maximumFileStemLength = 64
    /// What the file system rations the last path component in: `NAME_MAX` on
    /// APFS, HFS+ and every Unix file system the share sheet can reach. A
    /// `Character` count bounds nothing here (``BoundedText``): 64 of them can
    /// weigh hundreds of bytes.
    private static let maximumFileNameUTF8Bytes = 255
    /// Path separators, the characters Windows and iCloud Drive reject, and
    /// anything unprintable.
    private static let reservedFileNameCharacters = CharacterSet(charactersIn: #"/\:?%*|"<>"#)
        .union(.controlCharacters)
        .union(.illegalCharacters)

    /// The name the share sheet offers, e.g. `Thumsee Loop-2026-06-12.gpx`.
    /// Dated, because two walks of the same trail would otherwise export to the
    /// same file.
    static func fileName(for track: Track) -> String {
        // The suffix gets its bytes first: the date and the extension are what
        // make the name useful.
        let suffix = "-\(fileDateStyle.format(track.date)).gpx"
        let stem = fileStem(
            for: track.name,
            availableUTF8Bytes: maximumFileNameUTF8Bytes - suffix.utf8.count
        )
        return stem + suffix
    }

    /// The stem both halves of an archive are named after, the folder inside
    /// the `.zip` and the `.zip` itself, e.g. `Thumsee Loop-2026-06-12`.
    /// Budgeted for the longer of the two, so that both stay inside the bound.
    static func archiveStem(for track: Track) -> String {
        let suffix = "-\(fileDateStyle.format(track.date))"
        return fileStem(
            for: track.name,
            availableUTF8Bytes: maximumFileNameUTF8Bytes - suffix.utf8.count - archiveSuffixBytes
        ) + suffix
    }

    /// What one photograph is called on its way to a share sheet, e.g. `Thumsee
    /// Loop-3.jpeg`. Numbered, because a walk's photographs share its date.
    static func photoFileName(
        hikeTitle: String,
        position: Int,
        pathExtension: String
    ) -> String {
        let suffix = "-\(position)"
        // The dot as well as the extension.
        let extensionBytes = pathExtension.utf8.count + 1
        let stem = fileStem(
            for: hikeTitle,
            availableUTF8Bytes: maximumFileNameUTF8Bytes - suffix.utf8.count - extensionBytes
        )
        return "\(stem)\(suffix).\(pathExtension)"
    }

    /// What a walk's share card is called on its way to a share sheet, e.g.
    /// `Thumsee Loop-2026-06-12.jpeg`.
    static func shareCardFileName(hikeTitle: String, walkedOn date: Date) -> String {
        let suffix = "-\(fileDateStyle.format(date)).jpeg"
        let stem = fileStem(
            for: hikeTitle,
            availableUTF8Bytes: maximumFileNameUTF8Bytes - suffix.utf8.count
        )
        return stem + suffix
    }

    /// What `.gpx` and `.zip` each weigh.
    private static let archiveSuffixBytes = 4

    /// Reserved characters become hyphens rather than disappearing, so two
    /// hikes whose names differ only in punctuation still export to different
    /// files. A leading dot is dropped, because it would hide the file. Cut a
    /// whole grapheme at a time, as ``BoundedText`` does.
    private static func fileStem(for name: String, availableUTF8Bytes: Int) -> String {
        let replaced = name.unicodeScalars.map { scalar in
            reservedFileNameCharacters.contains(scalar) ? "-" : Character(scalar)
        }
        let trimmed = String(replaced)
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        var stem = String(trimmed.prefix(maximumFileStemLength))
        while stem.utf8.count > availableUTF8Bytes {
            stem.removeLast()
        }
        // Trimmed again because a cut can expose whitespace that was interior.
        let bounded = stem
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        // Four bytes, so it fits any budget a date and an extension leave.
        return bounded.isEmpty ? fallbackFileStem : bounded
    }
}

// MARK: - Staging

nonisolated extension GPXExport {
    /// Where a share writes the file it hands over: a directory of the app's
    /// own, so that ``purgeStagedExports(in:before:)`` sweeps nothing else out
    /// of `tmp`.
    static var stagingDirectory: URL {
        FileManager.default.temporaryDirectory
            .appending(path: "GPXExports", directoryHint: .isDirectory)
    }

    /// How long a staged file is left alone before a later share removes it.
    /// The share sheet copies it within seconds, so this is slack for a slow
    /// destination.
    private static let stagedExportLifetime: TimeInterval = 3600

    /// Writes the document to a file and returns its URL.
    ///
    /// A file, because a share sheet builds its "Copy to <App>" row by matching
    /// a *file* against the document types each app opens: a hike offered as
    /// bytes never appears to the GPX apps this export exists for. In a
    /// directory of its own, so the name can be exactly ``fileName(for:)``
    /// whatever an earlier export left.
    ///
    /// Not cancellable: the markup and the write check nothing, so a dismissed
    /// share leaves a staged file for ``purgeStagedExports(in:before:)``.
    @concurrent
    static func writeTemporaryFile(for track: Track) async throws -> URL {
        assertOffMainThread("GPX serialization must stay off the main thread")
        let directory = stagingDirectory
        purgeStagedExports(in: directory, before: .now - stagedExportLifetime)
        let staged = directory.appending(
            path: UUID().uuidString,
            directoryHint: .isDirectory
        )
        try FileManager.default.createDirectory(
            at: staged,
            withIntermediateDirectories: true
        )
        let url = staged.appending(
            path: fileName(for: track),
            directoryHint: .notDirectory
        )
        try data(for: track).write(to: url, options: .atomic)
        return url
    }

    /// Removes exports staged before `cutoff`.
    static func purgeStagedExports(in directory: URL, before cutoff: Date) {
        StagedFiles.purge(in: directory, before: cutoff)
    }
}

// MARK: - Sharing

/// The share sheet's view of a hike: a GPX file, written once the hiker picks a
/// destination and not before.
nonisolated struct HikeGPXFile: Transferable, Sendable {
    let track: GPXExport.Track

    /// The file and nothing beside it. Do not add a `DataRepresentation`:
    /// `loadItem`, which fills a share sheet's "Copy to <App>" row, answers
    /// with whichever was registered last, whatever the order here says, and
    /// the row would lose the file.
    ///
    /// `SentTransferredFile` copies by default, which is what lets a later
    /// export sweep the staged file.
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .gpx) { file in
            SentTransferredFile(try await GPXExport.writeTemporaryFile(for: file.track))
        }
        .suggestedFileName { GPXExport.fileName(for: $0.track) }
    }
}

nonisolated extension UTType {
    /// GPX has no system-declared type; this resolves because the app imports
    /// topografix's in its Info.plist (``GPXDocumentTypeTests``). Computed
    /// rather than stored, because another app installed later can supersede
    /// the declaration.
    static var gpx: UTType {
        UTType(importedAs: "com.topografix.gpx", conformingTo: .xml)
    }
}

@MainActor
extension GPXExport.Track {
    /// Reads `hike` where its SwiftData context lives.
    ///
    /// The community credit stands in for `<author>` when a hike has no GPX
    /// author of its own, or a file exported from somebody else's published
    /// route would not say whose it is. A file's own author wins where both
    /// exist.
    init(hike: Hike) {
        self.init(hike: hike, route: hike.route, places: hike.orderedPlaces.map(\.place))
    }

    /// The same, along `route` and with `places` in its order, as a hike's
    /// screen holds them: reading the hike's own line here would decode all of
    /// it on the main actor.
    init(hike: Hike, route: [RouteCoordinate], places: [TrailPlace]) {
        self.init(
            name: hike.displayTitle,
            trackDescription: hike.trackDescription,
            author: hike.author ?? hike.importedAuthorName,
            keywords: hike.keywords,
            date: hike.date,
            route: route,
            photographs: hike.photos.compactMap { photo in
                guard let coordinate = photo.coordinate else { return nil }
                return GPXExport.Photograph(
                    coordinate: RouteCoordinate(
                        latitude: coordinate.latitude,
                        longitude: coordinate.longitude
                    ),
                    capturedAt: photo.capturedAt,
                    credit: CommonsPhotoCredit(photo)
                )
            },
            places: places
        )
    }
}
