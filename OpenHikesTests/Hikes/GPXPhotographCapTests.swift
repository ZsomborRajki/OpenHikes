//
//  GPXPhotographCapTests.swift
//  OpenHikesTests
//
//  How many of a file's photographs one import keeps, and that the hiker is
//  told of the rest as of the places past theirs.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import Testing

@MainActor
@Suite("GPX photograph cap")
struct GPXPhotographCapTests {
    private static let limit = GPXImport.maximumPhotographs
    private static let start = Date(timeIntervalSince1970: 1_700_000_000)

    /// One track of about 1.1 km for each count, 5.5 km apart, with that many
    /// timed *Photo* waypoints on it, a second apart through the file.
    private static func file(photographs counts: [Int], places: Int = 0) -> String {
        var waypoints = (0..<places).map { #"<wpt lat="\#(47 + 0.00001 * Double($0))" lon="12"><name>P</name></wpt>"# }
        var tracks = ""
        var seconds = 0
        for (track, count) in counts.enumerated() {
            let south = 47 + 0.05 * Double(track)
            for index in 0..<count {
                let time = start.addingTimeInterval(Double(seconds)).formatted(.iso8601)
                let latitude = south + 0.01 * Double(index) / Double(count)
                waypoints.append(#"<wpt lat="\#(latitude)" lon="12"><time>\#(time)</time><name>Photo</name></wpt>"#)
                seconds += 1
            }
            tracks += #"<trk><name>Day \#(track + 1)</name><trkseg><trkpt lat="\#(south)" lon="12"/>"#
                + #"<trkpt lat="\#(south + 0.01)" lon="12"/></trkseg></trk>"#
        }
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <gpx version="1.1" creator="OpenHikesTests" xmlns="http://www.topografix.com/GPX/1/1">
        \(waypoints.joined(separator: "\n"))
        \(tracks)
        </gpx>
        """
    }

    private func imported(_ xml: String, picking picks: [Int] = []) async throws -> HikeImport.Imported {
        let context = try Fixture.modelContext()
        return try await withGPXFile(xml) { url in
            try await HikeImport.hikes(from: url, into: context) { _, _ in picks }
        }
    }

    @Test("exactly the cap imports every photograph and reports none cut")
    func exactlyTheCap() async throws {
        let result = try await imported(Self.file(photographs: [Self.limit]))

        #expect(result.hikes.first?.photos.count == Self.limit)
        #expect(result.unannouncedPlacesPastLimit == 0)
    }

    @Test("one past the cap keeps the file's first photographs and reports the one it cut")
    func onePastTheCap() async throws {
        let result = try await imported(Self.file(photographs: [Self.limit + 1]))

        let photos = try #require(result.hikes.first?.photos)
        #expect(photos.count == Self.limit)
        #expect(photos.map(\.capturedAt).max() == Self.start.addingTimeInterval(Double(Self.limit - 1)))
        #expect(result.unannouncedPlacesPastLimit == 1)
    }

    @Test("the photographs cut are counted with the places cut, and neither spends the other's cap")
    func bothCaps() async throws {
        let result = try await imported(
            Self.file(photographs: [Self.limit + 3], places: GPXImport.maximumPlaces + 2)
        )

        #expect(result.hikes.first?.photos.count == Self.limit)
        #expect(result.hikes.first?.places.count == GPXImport.maximumPlaces)
        #expect(result.unannouncedPlacesPastLimit == 5)
    }

    @Test("the chosen tracks share the cap in the file's order, and one left out spends none of it")
    func chosenTracksShareTheCap() async throws {
        let xml = Self.file(photographs: [Self.limit - 10, 40])

        #expect(try await imported(xml, picking: [0, 1]).hikes.map(\.photos.count) == [Self.limit - 10, 10])
        #expect(try await imported(xml, picking: [1]).hikes.map(\.photos.count) == [40])
    }

    @Test("the question about several tracks counts the photographs past the cap from the ticks")
    func theQuestionCountsThem() async throws {
        let contents = try GPXImport.contents(in: Self.file(photographs: [Self.limit - 10, 40]))
        let choice = GPXTrackChoice()
        async let answer = choice.ask(fileName: "trip.gpx", tracks: contents.tracks, unplacedWaypoints: 0)
        await settleDelegateHop(until: "the question to be put up") { choice.question != nil }

        #expect(choice.question?.placesPastLimit == 30)
        choice.toggle(0)
        #expect(choice.question?.placesPastLimit == 0)
        choice.confirm()
        #expect(await answer == [1])
    }
}
