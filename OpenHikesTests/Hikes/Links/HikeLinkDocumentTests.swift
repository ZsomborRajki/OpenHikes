//
//  HikeLinkDocumentTests.swift
//  OpenHikesTests
//
//  A link's document against the contract openhikes.app reads: the golden
//  documents, byte for byte where the app writes the bytes, and the rules the
//  reader refuses a document for.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import RealModule
import Testing

@Suite("A link's document")
struct HikeLinkDocumentTests {
    // MARK: The golden documents

    @Test("a golden line's points, heights, seconds and breaks encode to its own bytes", arguments: [
        "thumsee-walk", "drawn-trail",
    ])
    func goldenLine(named name: String) throws {
        let golden = try HikeLinkGolden.document(named: name)
        let line = HikeLinkLine(route: golden.route(), kind: golden.kind)
        #expect(line.points == golden.points)
        #expect(line.elevations == golden.elevations)
        #expect(line.seconds == golden.seconds)
        #expect(line.breaks == golden.breaks)
    }

    @Test("a golden document encodes to the same JSON, every key and every null", arguments: [
        "thumsee-walk", "drawn-trail",
    ])
    func goldenDocument(named name: String) throws {
        let golden = try HikeLinkGolden.document(named: name)
        let json = golden.json
        let figures = try #require(json["figures"] as? [String: Any])
        let places = try #require(json["places"] as? [[String: Any]])
        let document = HikeLinkDocument(
            title: try #require(json["title"] as? String),
            date: try #require(json["date"] as? String),
            kind: golden.kind,
            recorded: try #require(json["recorded"] as? Bool),
            sharedBy: json["sharedBy"] as? String,
            notes: json["notes"] as? String,
            tint: try #require(json["tint"] as? String),
            line: HikeLinkLine(route: golden.route(), kind: golden.kind),
            figures: HikeLinkDocument.Figures(
                distanceMeters: figures["distanceMeters"] as? Double,
                ascentMeters: figures["ascentMeters"] as? Double,
                descentMeters: figures["descentMeters"] as? Double,
                highestMeters: figures["highestMeters"] as? Double,
                lowestMeters: figures["lowestMeters"] as? Double,
                durationSeconds: figures["durationSeconds"] as? Double,
                movingSeconds: figures["movingSeconds"] as? Double,
                estimatedSeconds: figures["estimatedSeconds"] as? Double
            ),
            places: try places.map { place in
                HikeLinkDocument.Place(
                    latitude: try #require(place["latitude"] as? Double),
                    longitude: try #require(place["longitude"] as? Double),
                    name: try #require(place["name"] as? String),
                    kind: try #require(place["kind"] as? String),
                    note: place["note"] as? String
                )
            }
        )
        // Both read and written again with sorted keys, so the comparison is
        // of what the JSON says rather than of how either was laid out.
        let encoded = try JSONSerialization.jsonObject(with: document.encoded())
        let canonical = { (object: Any) in try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) }
        #expect(try canonical(encoded) == canonical(json))
    }

    @Test("the polyline is Google's: its own example at five decimals")
    func googleExample() {
        let route = [(38.5, -120.2), (40.7, -120.95), (43.252, -126.453)].map { latitude, longitude in
            RouteCoordinate(latitude: latitude, longitude: longitude)
        }
        #expect(HikeLinkPolyline.coordinates(route, factor: 1e5) == "_p~iF~ps|U_ulLnnqC_mqNvxq`@")
    }

    // MARK: Made from a hike

    private static let start = Date(timeIntervalSince1970: 1_780_000_000)

    private static func source(
        title: String = "Ridge Loop",
        timed: Bool = true,
        tintHex: String = "#c2410cff",
        places: [TrailPlace] = []
    ) -> HikeLinkDocument.Source {
        let route = (0..<6).map { index in
            RouteCoordinate(
                latitude: 47.6 + Double(index) * 0.001,
                longitude: 12.9,
                elevation: 600 + Double(index) * 20,
                timestamp: timed ? start.addingTimeInterval(Double(index) * 60) : nil
            )
        }
        return HikeLinkDocument.Source(
            title: title,
            date: start,
            recorded: timed,
            tintHex: tintHex,
            route: route,
            distanceMeters: route.lengthMeters,
            places: places,
            timeZone: TimeZone(identifier: "Europe/Berlin") ?? .gmt
        )
    }

    private static func decoded(_ source: HikeLinkDocument.Source) throws -> [String: Any] {
        let made = try HikeLinkDocument.make(from: source)
        return try #require(try JSONSerialization.jsonObject(with: made.data) as? [String: Any])
    }

    @Test("a timed line is a walk with its clock, and an untimed one a trail with an estimate")
    func walkAndTrail() throws {
        let walk = try Self.decoded(Self.source(timed: true))
        let walkFigures = try #require(walk["figures"] as? [String: Any])
        let walkLine = try #require(walk["line"] as? [String: Any])
        #expect(walk["kind"] as? String == "walk")
        #expect(walk["recorded"] as? Bool == true)
        #expect(walkFigures["durationSeconds"] as? Double == 300)
        #expect(walkFigures["estimatedSeconds"] is NSNull)
        #expect(walkLine["seconds"] is String)

        let trail = try Self.decoded(Self.source(timed: false))
        let trailFigures = try #require(trail["figures"] as? [String: Any])
        let trailLine = try #require(trail["line"] as? [String: Any])
        #expect(trail["kind"] as? String == "trail")
        #expect(trailFigures["durationSeconds"] is NSNull)
        #expect(trailFigures["movingSeconds"] is NSNull)
        #expect(trailFigures["estimatedSeconds"] is Double)
        #expect(trailLine["seconds"] is NSNull)
    }

    @Test("the format, the version, a null name and null notes are always written")
    func requiredKeys() throws {
        let document = try Self.decoded(Self.source())
        #expect(document["format"] as? String == "openhikes.share")
        #expect(document["version"] as? Int == 1)
        #expect(document["sharedBy"] is NSNull)
        #expect(document["notes"] is NSNull)
    }

    @Test("every property is a key of the JSON, with every optional nil")
    func everyPropertyIsWritten() throws {
        let line = HikeLinkLine(route: [RouteCoordinate(latitude: 47, longitude: 12)], kind: .trail)
        let figures = HikeLinkDocument.Figures(
            distanceMeters: nil,
            ascentMeters: nil,
            descentMeters: nil,
            highestMeters: nil,
            lowestMeters: nil,
            durationSeconds: nil,
            movingSeconds: nil,
            estimatedSeconds: nil
        )
        let place = HikeLinkDocument.Place(latitude: 47, longitude: 12, name: "Hut", kind: "shelter", note: nil)
        let document = HikeLinkDocument(
            title: "Ridge Loop",
            date: "2026-05-28",
            kind: .trail,
            recorded: false,
            sharedBy: nil,
            notes: nil,
            tint: HikeLinkDocument.defaultTint,
            line: line,
            figures: figures,
            places: [place]
        )
        #expect(try Self.keys(of: document) == Self.properties(of: document))
        #expect(try Self.keys(of: figures) == Self.properties(of: figures))
        #expect(try Self.keys(of: place) == Self.properties(of: place))
        #expect(try Self.keys(of: line) == Self.properties(of: line).subtracting(["pointCount"]))
    }

    private static func keys(of value: some Encodable) throws -> Set<String> {
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(value))
        return Set(try #require(json as? [String: Any]).keys)
    }

    /// The stored properties' names, without the underscore a wrapped one's
    /// storage has.
    private static func properties(of value: some Encodable) -> Set<String> {
        Set(Mirror(reflecting: value).children.compactMap { $0.label?.trimmingPrefix("_") }.map(String.init))
    }

    @Test("the day is the hike's where the phone is, and the tint loses its alpha")
    func dayAndTint() throws {
        // 1_780_000_000 is 2026-05-28 20:26 UTC: still the 28th in Berlin,
        // already the 29th in Tokyo.
        var source = Self.source()
        #expect(try Self.decoded(source)["date"] as? String == "2026-05-28")
        source.timeZone = TimeZone(identifier: "Asia/Tokyo") ?? .gmt
        #expect(try Self.decoded(source)["date"] as? String == "2026-05-29")
        #expect(try Self.decoded(source)["tint"] as? String == "#C2410C")
        #expect(HikeLinkDocument.tint("not a colour") == HikeLinkDocument.defaultTint)
    }

    @Test("a title is trimmed and bounded, and a hike with none is called Hike")
    func titles() {
        #expect(HikeLinkDocument.title("  Summit  ") == "Summit")
        #expect(HikeLinkDocument.title(String(repeating: "a", count: 300)).count == 128)
        #expect(HikeLinkDocument.title("   ") == String(localized: "Hike"))
    }

    @Test("places are named, kinded and noted as the reader takes them")
    func places() {
        let named = TrailPlace(latitude: 47.6, longitude: 12.9, name: "Hut", symbol: .shelter, note: "")
        let unnamed = TrailPlace(latitude: 47.61, longitude: 12.9, name: "", symbol: nil, note: "Water here")
        let sent = HikeLinkDocument.places([named, unnamed])
        #expect(sent.map(\.name) == ["Hut", String(localized: "Place")])
        #expect(sent.map(\.kind) == ["shelter", HikeLinkDocument.Place.unmarkedKind])
        #expect(sent.map(\.note) == [nil, "Water here"])

        let many = Array(repeating: named, count: HikeLinkDocument.maximumPlaces + 20)
        #expect(HikeLinkDocument.places(many).count == HikeLinkDocument.maximumPlaces)
    }

    @Test("places with long notes are fitted into their half of the budget, notes cut before places go")
    func placesFitTheirBudget() throws {
        // 200 places, each with the longest note the reader takes, in a
        // script of three bytes a character: 600 KiB of notes alone.
        let note = String(repeating: "山", count: HikeLinkDocument.maximumNoteCharacters)
        var source = Self.source()
        source.route = Array(source.route.prefix(2))
        source.places = (0..<200).map { index in
            TrailPlace(latitude: 47.6 + Double(index) * 1e-4, longitude: 12.9, name: "Place \(index)", note: note)
        }
        let made = try HikeLinkDocument.make(from: source)
        #expect(made.data.count <= HikeLinkDocument.maximumBytes)

        let json = try #require(try JSONSerialization.jsonObject(with: made.data) as? [String: Any])
        let places = try #require(json["places"] as? [[String: Any]])
        #expect(places.count == 200)
        let notes = places.compactMap { $0["note"] as? String }
        #expect(notes.count == 200)
        #expect(notes.allSatisfy { $0.count < HikeLinkDocument.maximumNoteCharacters })
    }

    @Test("places too many for their budget even without notes keep the first that fit, in order")
    func placesBeyondTheBudget() {
        // Four bytes a character: 500 such names are more than half the
        // document before a single note.
        let name = String(repeating: "🏔", count: 128)
        let places = (0..<HikeLinkDocument.maximumPlaces).map { index in
            HikeLinkDocument.Place(latitude: 47, longitude: 12, name: name, kind: "\(index)", note: nil)
        }
        let fitted = HikeLinkDocument.fitted(places)
        #expect(fitted.count < places.count)
        #expect(fitted.map(\.kind) == places.prefix(fitted.count).map(\.kind))
    }

    @Test("a line twice the reader's point limit that fits the byte budget is thinned within the limit")
    func thinnedToThePointLimit() throws {
        // Two bytes a point and one a height: small enough that bytes alone
        // would let one point too many through.
        let count = HikeLinkDocument.maximumPoints * 2
        var source = Self.source(timed: false)
        source.route = (0..<count).map { index in
            RouteCoordinate(latitude: 47, longitude: 12 + Double(index) * 1e-5, elevation: 500)
        }
        source.distanceMeters = source.route.lengthMeters
        let made = try HikeLinkDocument.make(from: source)

        let json = try #require(try JSONSerialization.jsonObject(with: made.data) as? [String: Any])
        let line = try #require(json["line"] as? [String: Any])
        let points = HikeLinkGolden.coordinates(try #require(line["points"] as? String))
        #expect(points.count <= HikeLinkDocument.maximumPoints)
        #expect(made.data.count <= HikeLinkDocument.maximumBytes)
    }

    @Test("a line of fewer than two points is nothing to share")
    func tooShort() {
        var source = Self.source()
        source.route = Array(source.route.prefix(1))
        #expect(throws: HikeLinkFailure.nothingToShare) {
            try HikeLinkDocument.make(from: source)
        }
    }

    @Test("one hike makes the same bytes twice, and a renamed one other bytes")
    func digest() throws {
        let first = try HikeLinkDocument.make(from: Self.source())
        let again = try HikeLinkDocument.make(from: Self.source())
        let renamed = try HikeLinkDocument.make(from: Self.source(title: "Ridge Loop, Again"))
        #expect(first.digest == again.digest)
        #expect(first.data == again.data)
        #expect(first.digest != renamed.digest)
        #expect(first.digest.count == 64)
    }

    @Test("a line too long for the budget is thinned until it fits, its ends and pauses kept")
    func thinnedToFit() throws {
        let count = 120_000
        let route = (0..<count).map { index in
            RouteCoordinate(
                latitude: 47 + Double(index) * 9e-5,
                longitude: 12 + sin(Double(index) / 50) * 0.01,
                elevation: 600 + sin(Double(index) / 300) * 400,
                timestamp: Self.start.addingTimeInterval(Double(index)),
                boundary: index == count / 2 ? .paused : nil
            )
        }
        var source = Self.source()
        source.route = route
        source.distanceMeters = route.lengthMeters
        let made = try HikeLinkDocument.make(from: source)
        #expect(made.data.count <= HikeLinkDocument.maximumBytes)

        let json = try #require(try JSONSerialization.jsonObject(with: made.data) as? [String: Any])
        let line = try #require(json["line"] as? [String: Any])
        let points = HikeLinkGolden.coordinates(try #require(line["points"] as? String))
        #expect(points.count < count)
        let first = try #require(points.first)
        let last = try #require(points.last)
        #expect(first.latitude.isApproximatelyEqual(to: route[0].latitude, absoluteTolerance: 1e-6))
        #expect(last.latitude.isApproximatelyEqual(to: route[count - 1].latitude, absoluteTolerance: 1e-6))
        #expect((line["breaks"] as? [Int])?.count == 1)
        #expect(HikeLinkGolden.integers(try #require(line["seconds"] as? String)).count == points.count)
        // The figures are the whole line's, not the thinned one's.
        let figures = try #require(json["figures"] as? [String: Any])
        #expect(figures["durationSeconds"] as? Double == Double(count - 1))
    }
}
