//
//  HikeLinkGolden.swift
//  OpenHikesTests
//
//  The golden documents openhikes.app's reader is tested against, copied
//  from the OpenHikes Web repository (`src/lib/hikes/fixtures/`, written by
//  `scripts/share-fixtures.ts`), and a decoder for their streams written
//  apart from the app's encoder, so the two can be held to the same bytes.
//
//  Copy them again when the web side writes new ones.
//

import Foundation
@testable import OpenHikes
import OpenHikesData

enum HikeLinkGolden {
    /// One golden document, parsed.
    struct Document {
        let json: [String: Any]
        let line: [String: Any]

        var points: String { line["points"] as? String ?? "" }
        var elevations: String? { line["elevations"] as? String }
        var seconds: String? { line["seconds"] as? String }
        var breaks: [Int] { line["breaks"] as? [Int] ?? [] }
        var kind: HikeLinkDocument.Kind { json["kind"] as? String == "walk" ? .walk : .trail }

        /// The route the document's line describes, as a hike would hold it:
        /// heights in metres, times from `start`, and a pause on each break.
        func route(start: Date = HikeLinkGolden.start) -> [RouteCoordinate] {
            let coordinates = HikeLinkGolden.coordinates(points)
            let heights = elevations.map(HikeLinkGolden.integers)
            let clock = seconds.map(HikeLinkGolden.integers)
            let starts = Set(breaks)
            return coordinates.indices.map { index in
                RouteCoordinate(
                    latitude: coordinates[index].latitude,
                    longitude: coordinates[index].longitude,
                    elevation: heights.map { Double($0[index]) / HikeLinkGolden.decimetersPerMeter },
                    timestamp: clock.map { start.addingTimeInterval(TimeInterval($0[index])) },
                    boundary: starts.contains(index) ? .paused : nil
                )
            }
        }
    }

    /// When a golden route's clock starts: any moment will do, since the
    /// document holds seconds from the first point.
    static let start = Date(timeIntervalSince1970: startSeconds)
    private static let startSeconds: TimeInterval = 1_780_000_000
    static let decimetersPerMeter = 10.0

    private static let offset = 63
    private static let digitMask = 0x1f
    private static let continuation = 0x20
    private static let digitBits = 5

    /// The golden document named `name`, from this bundle.
    static func document(named name: String) throws -> Document {
        guard let url = Bundle(for: BundleAnchor.self).url(forResource: "\(name).share", withExtension: "json")
        else { throw CocoaError(.fileNoSuchFile) }
        let data = try Data(contentsOf: url)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let line = json["line"] as? [String: Any]
        else { throw CocoaError(.fileReadCorruptFile) }
        return Document(json: json, line: line)
    }

    /// The coordinates in a polyline written at six decimals.
    static func coordinates(_ text: String, factor: Double = 1e6) -> [(latitude: Double, longitude: Double)] {
        let values = differences(text)
        var latitude = 0
        var longitude = 0
        return stride(from: 0, to: values.count - 1, by: 2).map { index in
            latitude += values[index]
            longitude += values[index + 1]
            return (Double(latitude) / factor, Double(longitude) / factor)
        }
    }

    /// The pieces a reader cuts a line of `count` points into at its
    /// `breaks`, as `routePieceRanges` in the web's `src/lib/hikes/route.ts`
    /// does: each break starts a new piece. The web draws a piece of two
    /// points or more as a line, and one of a single point as nothing.
    static func pieces(count: Int, breaks: [Int]) -> [Range<Int>] {
        var pieces: [Range<Int>] = []
        var opening = 0
        for index in breaks where index > opening && index < count {
            pieces.append(opening..<index)
            opening = index
        }
        if count > opening { pieces.append(opening..<count) }
        return pieces
    }

    /// The whole numbers in an integer stream.
    static func integers(_ text: String) -> [Int] {
        var total = 0
        return differences(text).map { difference in
            total += difference
            return total
        }
    }

    /// Every difference a stream holds, read five bits at a time.
    private static func differences(_ text: String) -> [Int] {
        var values: [Int] = []
        var accumulated = 0
        var shift = 0
        for scalar in text.unicodeScalars {
            let digit = Int(scalar.value) - offset
            accumulated |= (digit & digitMask) << shift
            shift += digitBits
            if digit < continuation {
                values.append(accumulated & 1 == 1 ? -((accumulated + 1) >> 1) : accumulated >> 1)
                accumulated = 0
                shift = 0
            }
        }
        return values
    }

    private final class BundleAnchor {}
}
