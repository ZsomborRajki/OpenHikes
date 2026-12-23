//
//  HikeLinkDocument.swift
//  OpenHikes
//
//  What a link holds: the document openhikes.app reads, "openhikes.share"
//  version 1. Its specification is the header of
//  `src/lib/hikes/share-document.ts` in the OpenHikes Web repository, and
//  `HikeLinkDocumentTests` holds this encoder to that repository's golden
//  documents. What follows is only what the app decides inside the rules.
//
//  - The hike's day goes without its time, so a recipient never learns when the
//    hiker left home.
//  - No identifier goes, neither the hike's nor the account's. CloudKit stamps
//    the record's creator, and the Worker that serves the page asks only for
//    the document.
//  - Nor do the GPX file's author and keywords, the photographs, the raw and
//    original lines or the edit history.
//  - `sharedBy` and `notes` are always `null`: the app asks for neither, so
//    nothing the hiker typed for them could leave.
//

import CryptoKit
import Foundation
import OpenHikesData
import OpenHikesShared

/// An optional written as `null` when it is `nil`: the reader requires every
/// key, and a synthesized encoder leaves a missing one out.
@propertyWrapper
nonisolated struct WritesNull<Value: Encodable & Equatable & Sendable>: Encodable, Equatable, Sendable {
    // `let`, because Swift 6 refuses a mutable wrapped property in a type that
    // is itself marked `nonisolated`.
    let wrappedValue: Value?

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(wrappedValue)
    }
}

/// A property's name is its key, and every optional, in the parts and the line
/// too, is ``WritesNull``.
nonisolated struct HikeLinkDocument: Encodable, Equatable, Sendable {
    /// What the reader checks first: it refuses anything else.
    static let format = "openhikes.share"
    static let version = 1
    /// In UTF-8. The reader refuses more, so a line is thinned to fit.
    static let maximumBytes = 524_288
    static let maximumPoints = 150_000
    static let maximumPlaces = 500

    enum Kind: String, Encodable, Sendable {
        /// A line that carries times: recorded, or a GPX file with them.
        case walk = "walk"
        /// A line with no clock: drawn, or a GPX file without times.
        case trail = "trail"
    }

    /// Each `nil` where the app has none for the line.
    struct Figures: Encodable, Equatable, Sendable {
        @WritesNull var distanceMeters: Double?
        @WritesNull var ascentMeters: Double?
        @WritesNull var descentMeters: Double?
        @WritesNull var highestMeters: Double?
        @WritesNull var lowestMeters: Double?
        @WritesNull var durationSeconds: Double?
        @WritesNull var movingSeconds: Double?
        @WritesNull var estimatedSeconds: Double?
    }

    struct Place: Encodable, Equatable, Sendable {
        var latitude: Double
        var longitude: Double
        var name: String
        /// The place's symbol, lowercased, or ``unmarkedKind``. The reader
        /// draws a plain pin for a kind it does not know.
        var kind: String
        @WritesNull var note: String?

        static let unmarkedKind = "place"
    }

    // The static two again, because only a stored property is encoded.
    let format = Self.format
    let version = Self.version
    var title: String
    /// The hike's calendar day where the phone is, `YYYY-MM-DD`.
    var date: String
    var kind: Kind
    /// Whether OpenHikes recorded the line, on the phone or the watch.
    var recorded: Bool
    @WritesNull var sharedBy: String?
    @WritesNull var notes: String?
    /// `#RRGGBB`.
    var tint: String
    var line: HikeLinkLine
    var figures: Figures
    var places: [Place]

    /// Sorted keys, so one hike always encodes to the same bytes and its digest
    /// says whether it changed.
    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    /// SHA-256 in lowercase hex: what ``HikeShareLink/digest`` holds.
    static func digest(of data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - Making one from a hike

nonisolated extension HikeLinkDocument {
    /// What a document is made from, read off a hike on the main actor: values
    /// only, so that everything route-sized can happen off it.
    struct Source: Sendable {
        var title: String
        var date: Date
        var recorded: Bool
        var tintHex: String
        /// The line as the hike's screen read it: see ``ShownLine``.
        var route: [RouteCoordinate]
        var distanceMeters: Double
        /// In the order the hike's screen lists them.
        var places: [TrailPlace]
        /// Where the hike's day is read: the phone's.
        var timeZone: TimeZone = .autoupdatingCurrent
    }

    /// The document for `source`, encoded and thinned to fit, with its digest.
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

    /// The document's bytes, with its line thinned until they fit. The figures
    /// stay the whole line's.
    ///
    /// Each try asks for fewer points by how far over the budget the last one
    /// was, so a long recording fits in a few encodings. One that would pass
    /// below the points that draw every run (``HikeLinkLine/anchorCount(of:)``)
    /// asks for exactly those first, or runs would give way that all fit.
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

    /// How much further than the overshoot each thinning goes, so the next try
    /// does not land a byte over.
    private static let thinningMargin = 1.05

    /// As the reader takes it: trimmed, 1 to 128 characters, and the word
    /// *Hike* for one with no name.
    static func title(_ raw: String) -> String {
        HikeTitle.bounded(raw) ?? String(localized: "Hike")
    }

    /// In Gregorian years, whatever calendar the phone uses.
    static func day(of date: Date, in timeZone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 1, parts.month ?? 1, parts.day ?? 1)
    }

    /// Without the alpha the map line keeps, or the default for a stored value
    /// that is not a color.
    static func tint(_ hex: String) -> String {
        let digits = hex.dropFirst().prefix(6)
        guard hex.hasPrefix("#"), digits.count == 6, digits.allSatisfy(\.isHexDigit) else {
            return defaultTint
        }
        return "#" + digits.uppercased()
    }

    /// `Hike.defaultTintHex`, spelled here because that one is the main actor's
    /// and this runs off it.
    static let defaultTint = "#1B7F3B"

    /// In whole metres and seconds, as the hike's screen shows them: a duration
    /// and a moving time for a walk, and for a trail with heights the time
    /// ``WalkingTimeEstimate`` gives it.
    static func figures(distanceMeters: Double, statistics: HikeRouteStatistics, kind: Kind) -> Figures {
        let ascent = statistics.elevation.gainMeters?.rounded()
        let descent = statistics.elevation.lossMeters?.rounded()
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
            highestMeters: statistics.elevation.highMeters?.rounded(),
            lowestMeters: statistics.elevation.lowMeters?.rounded(),
            durationSeconds: kind == .walk ? statistics.duration?.rounded() : nil,
            movingSeconds: kind == .walk ? statistics.movingDuration?.rounded() : nil,
            estimatedSeconds: estimate
        )
    }

    /// The places as the reader takes them: on the map, at most
    /// ``maximumPlaces``, and each named, by the word for what it is where it
    /// has no name.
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

    /// What the reader takes on a place.
    static let maximumNoteCharacters = 1024

    /// Half the document, so the line keeps the other half to be thinned into.
    static let maximumPlaceBytes = maximumBytes / 2

    /// Tried longest first, while the places weigh too much: every note is cut
    /// to the same length, so no place loses its note to another's.
    private static let noteSteps = [maximumNoteCharacters, maximumNoteCharacters / 4, maximumNoteCharacters / 16, 0]

    /// `places` within ``maximumPlaceBytes``: their notes cut shorter until
    /// they fit, and, where names alone do not, the first places along the line
    /// that do.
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

    /// Or more: slashes are escaped here, as the document does not escape them.
    private static func weight(of places: [Place]) -> Int {
        (try? JSONEncoder().encode(places).count) ?? .max
    }
}

nonisolated extension HikeLinkDocument.Place {
    /// With no note for a length of zero.
    func withNote(cutTo length: Int) -> Self {
        Self(
            latitude: latitude,
            longitude: longitude,
            name: name,
            kind: kind,
            note: length > 0 ? BoundedText.bounded(note, to: TextBound(characters: length)) : nil
        )
    }
}
