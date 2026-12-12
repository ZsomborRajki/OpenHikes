//
//  HikeLinkDocument.swift
//  OpenHikes
//
//  What a link holds: the document openhikes.app reads, "openhikes.share"
//  version 1.
//
//  The specification is not here. It is the header of
//  `src/lib/hikes/share-document.ts` in the OpenHikes Web repository, which
//  reads every document a link leads to and refuses one that breaks a rule,
//  so this encoder follows that text and the golden documents beside it
//  (`HikeLinkDocumentTests` holds the two to the same bytes). What follows is
//  only what the app decides inside the rules.
//
//  ## What goes, and what stays
//
//  The line, its heights, its clock as seconds from its first point, its
//  pauses, the app's own figures for it, its places and its colour. The day
//  goes without its time, so a recipient learns which day a hike was walked
//  and how long it took, never when the hiker left home. No identifier goes:
//  not the hike's, not the account's (CloudKit stamps the record's creator,
//  and the Worker that serves the page asks only for the document). Nor do
//  the GPX file's author and keywords, the photographs, the raw and original
//  lines or the edit history.
//
//  `sharedBy` and `notes` are always `null`. The contract lets a hiker add a
//  name and their notes when they choose to, and this flow asks nothing: a
//  tap makes the link. A form that offers both is a later change, and until
//  it exists nothing the hiker typed for themselves leaves.
//
//  ## Built off the main actor
//
//  ``Source`` is read on the main actor, where a `Hike` lives, and holds
//  values only. Everything route-sized (the figures, the streams, the
//  encoding and the thinning) happens in ``make(from:)``, which a caller runs
//  off it.
//

import CryptoKit
import Foundation
import OpenHikesData
import OpenHikesShared

/// The document a link holds, as the app writes it.
nonisolated struct HikeLinkDocument: Encodable, Equatable, Sendable {
    /// The format and version the reader checks first: anything else is a
    /// document it refuses.
    static let format = "openhikes.share"
    static let version = 1
    /// The most a document may weigh in UTF-8, past which the reader refuses
    /// it, and which a line is thinned to fit.
    static let maximumBytes = 524_288
    /// The most points a line may hold.
    static let maximumPoints = 150_000
    /// The most places a document may list.
    static let maximumPlaces = 500

    enum Kind: String, Encodable, Sendable {
        /// A line that carries times: recorded, or a GPX file with them.
        case walk = "walk"
        /// A line with no clock: drawn, or a GPX file without times.
        case trail = "trail"
    }

    /// The app's own figures for the line, each `nil` where it has none.
    struct Figures: Encodable, Equatable, Sendable {
        var distanceMeters: Double?
        var ascentMeters: Double?
        var descentMeters: Double?
        var highestMeters: Double?
        var lowestMeters: Double?
        var durationSeconds: Double?
        var movingSeconds: Double?
        var estimatedSeconds: Double?

        // Every key written, `null` where there is no figure: the reader
        // requires each one present. A synthesized conformance would leave a
        // missing figure out.
        func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(distanceMeters, forKey: .distanceMeters)
            try container.encode(ascentMeters, forKey: .ascentMeters)
            try container.encode(descentMeters, forKey: .descentMeters)
            try container.encode(highestMeters, forKey: .highestMeters)
            try container.encode(lowestMeters, forKey: .lowestMeters)
            try container.encode(durationSeconds, forKey: .durationSeconds)
            try container.encode(movingSeconds, forKey: .movingSeconds)
            try container.encode(estimatedSeconds, forKey: .estimatedSeconds)
        }

        private enum CodingKeys: String, CodingKey {
            case distanceMeters = "distanceMeters"
            case ascentMeters = "ascentMeters"
            case descentMeters = "descentMeters"
            case highestMeters = "highestMeters"
            case lowestMeters = "lowestMeters"
            case durationSeconds = "durationSeconds"
            case movingSeconds = "movingSeconds"
            case estimatedSeconds = "estimatedSeconds"
        }
    }

    /// One of the hike's places.
    struct Place: Encodable, Equatable, Sendable {
        var latitude: Double
        var longitude: Double
        var name: String
        /// The place's symbol, lowercased, or ``unmarkedKind`` for one with
        /// none. The reader draws a plain pin for a kind it does not know.
        var kind: String
        var note: String?

        /// The kind a place with no symbol is sent as.
        static let unmarkedKind = "place"

        func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(latitude, forKey: .latitude)
            try container.encode(longitude, forKey: .longitude)
            try container.encode(name, forKey: .name)
            try container.encode(kind, forKey: .kind)
            try container.encode(note, forKey: .note)
        }

        private enum CodingKeys: String, CodingKey {
            case latitude = "latitude"
            case longitude = "longitude"
            case name = "name"
            case kind = "kind"
            case note = "note"
        }
    }

    var title: String
    /// The hike's calendar day where the phone is, `YYYY-MM-DD`.
    var date: String
    var kind: Kind
    /// Whether OpenHikes recorded the line, on the phone or the watch.
    var recorded: Bool
    var sharedBy: String?
    var notes: String?
    /// The line's colour, `#RRGGBB`.
    var tint: String
    var line: HikeLinkLine
    var figures: Figures
    var places: [Place]

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(Self.format, forKey: .format)
        try container.encode(Self.version, forKey: .version)
        try container.encode(title, forKey: .title)
        try container.encode(date, forKey: .date)
        try container.encode(kind, forKey: .kind)
        try container.encode(recorded, forKey: .recorded)
        try container.encode(sharedBy, forKey: .sharedBy)
        try container.encode(notes, forKey: .notes)
        try container.encode(tint, forKey: .tint)
        try container.encode(line, forKey: .line)
        try container.encode(figures, forKey: .figures)
        try container.encode(places, forKey: .places)
    }

    private enum CodingKeys: String, CodingKey {
        case format = "format"
        case version = "version"
        case title = "title"
        case date = "date"
        case kind = "kind"
        case recorded = "recorded"
        case sharedBy = "sharedBy"
        case notes = "notes"
        case tint = "tint"
        case line = "line"
        case figures = "figures"
        case places = "places"
    }

    /// The document as the record holds it.
    ///
    /// Sorted keys, so one hike always encodes to the same bytes and its
    /// digest says whether it changed. Slashes unescaped, because nothing
    /// here is read as HTML and `\/` only costs bytes.
    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    /// SHA-256 of `data`, in lowercase hex: what ``HikeShareLink/digest``
    /// holds.
    static func digest(of data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - Making one from a hike

nonisolated extension HikeLinkDocument {
    /// What a document is made from, read off a hike on the main actor:
    /// values only, so the rest can happen anywhere.
    struct Source: Sendable {
        var title: String
        var date: Date
        var recorded: Bool
        var tintHex: String
        /// The line as the hike's screen read it — see ``ShownLine``.
        var route: [RouteCoordinate]
        var distanceMeters: Double
        /// The places in the order the hike's screen lists them.
        var places: [TrailPlace]
        /// Where the hike's day is read. The phone's, in Gregorian years: a
        /// Buddhist or Japanese calendar numbers the year differently, and
        /// the document's is Gregorian.
        var timeZone: TimeZone = .autoupdatingCurrent
    }

    /// The document for `source`, encoded and thinned to fit, with the
    /// digest a ``HikeShareLink`` keeps.
    ///
    /// Throws ``HikeLinkFailure/nothingToShare`` for a line of fewer than two
    /// points, which the reader would refuse.
    static func make(from source: Source) throws(HikeLinkFailure) -> (data: Data, digest: String) {
        let route = source.route.filter { Mercator.isRepresentable(latitude: $0.latitude, longitude: $0.longitude) }
        guard route.count >= 2 else { throw .nothingToShare }
        let statistics = HikeRouteStatistics(distanceMeters: source.distanceMeters, route: route)
        let kind: Kind = statistics.duration == nil ? .trail : .walk
        var document = Self(
            title: title(source.title),
            date: day(of: source.date, in: source.timeZone),
            kind: kind,
            recorded: source.recorded,
            sharedBy: nil,
            notes: nil,
            tint: tint(source.tintHex),
            line: HikeLinkLine(route: route, kind: kind),
            figures: figures(distanceMeters: source.distanceMeters, statistics: statistics, kind: kind),
            places: fitted(places(source.places))
        )
        let data = try fitted(&document, route: route)
        return (data, digest(of: data))
    }

    /// The document's bytes, with its line thinned until they fit: points,
    /// heights, seconds and breaks together, and every walked run kept a
    /// line whenever a document of the points that draw every run fits
    /// (``HikeLinkLine/thinned(_:toAtMost:)`` says which points stay). The
    /// figures stay the whole line's.
    ///
    /// Each try asks for fewer points by how far over the budget the last
    /// one was, so a long recording fits in a few encodings rather than one
    /// per point dropped. A try that would ask for fewer than those points
    /// (``HikeLinkLine/anchorCount(of:)``) asks for exactly them first: a
    /// shrink by the overshoot and its margin passes below them whenever
    /// they alone come within the margin of the budget, and runs would give
    /// way that all fit.
    private static func fitted(_ document: inout Self, route: [RouteCoordinate]) throws(HikeLinkFailure) -> Data {
        var budget = min(route.count, maximumPoints)
        // Read only once a try is over, since a line that fits needs none.
        var anchors: Int?
        while true {
            if budget < route.count {
                let thinned = HikeLinkLine.thinned(route, toAtMost: budget)
                document.line = HikeLinkLine(route: thinned, kind: document.kind)
            }
            guard let data = try? document.encoded() else { throw .unavailable }
            if data.count <= maximumBytes, document.line.pointCount <= maximumPoints { return data }
            // Two points are as thin as a line gets. A document still over
            // budget then is over it for its places, which are capped.
            let points = document.line.pointCount
            guard points > 2 else { throw .unavailable }
            let overBy = Double(data.count) / Double(maximumBytes)
            let fewer = Int((Double(points) / (overBy * thinningMargin)).rounded(.down))
            budget = max(2, min(points - 1, fewer))
            let floor = anchors ?? HikeLinkLine.anchorCount(of: route)
            anchors = floor
            // Still fewer than this try, so the loop ends all the same.
            if points > floor, budget < floor { budget = floor }
        }
    }

    /// How much further than the overshoot each thinning goes, so the next
    /// try fits rather than landing a byte over.
    private static let thinningMargin = 1.05

    /// The hike's name as the reader takes it: trimmed, 1 to 128
    /// characters, and the word *Hike* for one with no name at all.
    static func title(_ raw: String) -> String {
        HikeTitle.bounded(raw) ?? String(localized: "Hike")
    }

    /// `date`'s calendar day in `timeZone`, `YYYY-MM-DD`.
    static func day(of date: Date, in timeZone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 1, parts.month ?? 1, parts.day ?? 1)
    }

    /// The tint without the alpha the map line keeps, `#RRGGBB` in capitals,
    /// or the default green for a stored value that is not a colour.
    static func tint(_ hex: String) -> String {
        let digits = hex.dropFirst().prefix(6)
        guard hex.hasPrefix("#"), digits.count == 6, digits.allSatisfy(\.isHexDigit) else {
            return defaultTint
        }
        return "#" + digits.uppercased()
    }

    /// `Hike.defaultTintHex`, spelled here because that one is the main
    /// actor's and this runs off it.
    static let defaultTint = "#1B7F3B"

    /// The whole line's figures, in whole metres and seconds, as the hike's
    /// screen shows them: a duration and a moving time for a walk, and for a
    /// trail with heights the walking time ``WalkingTimeEstimate`` gives it.
    static func figures(distanceMeters: Double, statistics: HikeRouteStatistics, kind: Kind) -> Figures {
        let meters = { (measure: Measurement<UnitLength>?) in
            measure.map { $0.converted(to: .meters).value.rounded() }
        }
        let ascent = meters(statistics.elevationGain)
        let descent = meters(statistics.elevationLoss)
        let estimate: Double? = {
            guard kind == .trail, distanceMeters > 0, let ascent, let descent else { return nil }
            let seconds = WalkingTimeEstimate.seconds(
                distanceMeters: distanceMeters,
                ascentMeters: ascent,
                descentMeters: descent
            )
            return seconds.rounded()
        }()
        return Figures(
            distanceMeters: distanceMeters.isFinite ? max(0, distanceMeters.rounded()) : nil,
            ascentMeters: ascent,
            descentMeters: descent,
            highestMeters: meters(statistics.maxElevation),
            lowestMeters: meters(statistics.minElevation),
            durationSeconds: kind == .walk ? statistics.duration?.rounded() : nil,
            movingSeconds: kind == .walk ? statistics.movingDuration?.rounded() : nil,
            estimatedSeconds: estimate
        )
    }

    /// The places as the reader takes them: on the map, at most
    /// ``maximumPlaces``, each named (its own name, or the word for what it
    /// is), with a note only where it has one.
    static func places(_ places: [TrailPlace]) -> [Place] {
        let onTheMap = places.filter { Mercator.isRepresentable(latitude: $0.latitude, longitude: $0.longitude) }
        return onTheMap.prefix(maximumPlaces).map { place in
            Place(
                latitude: place.latitude,
                longitude: place.longitude,
                name: HikeTitle.bounded(place.displayName) ?? String(localized: "Place"),
                kind: place.symbol?.rawValue.lowercased() ?? Place.unmarkedKind,
                note: BoundedText.bounded(place.note, to: TextBound(characters: maximumNoteCharacters))
            )
        }
    }

    /// The longest note the reader takes on a place.
    static let maximumNoteCharacters = 1024

    /// The most the places may weigh: half the document, so however many
    /// there are and however long their notes, the line keeps the other half
    /// to be thinned into.
    static let maximumPlaceBytes = maximumBytes / 2

    /// The note lengths tried, longest first, while the places weigh more
    /// than ``maximumPlaceBytes``: every note cut to the same length, so no
    /// place loses its note to make room for another's.
    private static let noteSteps = [maximumNoteCharacters, maximumNoteCharacters / 4, maximumNoteCharacters / 16, 0]

    /// `places` within ``maximumPlaceBytes``: their notes cut shorter until
    /// they fit, and, where even names alone do not, the most places that
    /// fit, in the order they come along the line.
    static func fitted(_ places: [Place]) -> [Place] {
        for length in noteSteps {
            let cut = places.map { $0.withNote(cutTo: length) }
            if weight(of: cut) <= maximumPlaceBytes { return cut }
        }
        let bare = places.map { $0.withNote(cutTo: 0) }
        var fitting = 0
        var tooMany = bare.count + 1
        while tooMany - fitting > 1 {
            let middle = (fitting + tooMany) / 2
            if weight(of: Array(bare.prefix(middle))) <= maximumPlaceBytes {
                fitting = middle
            } else {
                tooMany = middle
            }
        }
        return Array(bare.prefix(fitting))
    }

    /// What `places` weigh as the document writes them, or more: slashes
    /// escaped here, as the document does not escape them.
    private static func weight(of places: [Place]) -> Int {
        (try? JSONEncoder().encode(places).count) ?? .max
    }
}

nonisolated extension HikeLinkDocument.Place {
    /// The place with its note cut to `length` characters, or with none for
    /// a length of zero.
    func withNote(cutTo length: Int) -> Self {
        var cut = self
        cut.note = length > 0 ? BoundedText.bounded(note, to: TextBound(characters: length)) : nil
        return cut
    }
}
