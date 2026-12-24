//
//  GPXImportPhotographTests.swift
//  OpenHikesTests
//
//  The read-back half of #473: a `<wpt>` the file marked as a photograph
//  becomes a place on the trail, and every waypoint that is not one is left
//  exactly where it was.
//
//  A suite of its own rather than an extension on `GPXImportTests`, because
//  what it needs is not that suite's fixtures: almost every case here is a
//  file shaped wrong on purpose — a symbol that does not match, a waypoint
//  with no `<time>`, a file with no track at all — and those are the subject
//  rather than variations on a well-formed one.
//
//  The sharpest test in here is `ignoresWaypointsThatAreTheGeometry`. A file
//  whose `<wpt>`s are its only geometry has just had them read as the line,
//  and reading them a second time as photographs would pin one to every
//  vertex of the track it had drawn.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import RealModule
import Testing

@Suite("GPX photo waypoints on the way in")
struct GPXImportPhotographTests {
    // MARK: Fixtures

    private static let photographTime = "2026-06-01T08:10:00Z"
    private static let photographLatitude = 47.7100
    private static let photographLongitude = 12.9100

    /// A file with a real track and one waypoint, whose `<name>` and `<sym>`
    /// the caller chooses. The track's own points sit nowhere near the
    /// waypoint, so a coordinate appearing in the wrong place is visible.
    private static func file(
        waypoint: String?,
        name: String = GPXExport.photographName,
        symbol: String = GPXExport.photographSymbol,
        time: String? = photographTime
    ) -> String {
        let waypointXML = waypoint ?? """
            <wpt lat="\(photographLatitude)" lon="\(photographLongitude)">
                <ele>930.0</ele>
                \(time.map { "<time>\($0)</time>" } ?? "")
                <name>\(name)</name>
                <sym>\(symbol)</sym>
            </wpt>
        """
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <gpx version="1.1" creator="OpenHikesTests" xmlns="http://www.topografix.com/GPX/1/1">
        \(waypointXML)
            <trk>
            <name>Thumsee Loop</name>
            <trkseg>
                <trkpt lat="47.6300" lon="12.8600"><ele>600.0</ele><time>2026-06-01T08:05:00Z</time></trkpt>
                <trkpt lat="47.6310" lon="12.8600"><ele>620.0</ele><time>2026-06-01T08:06:00Z</time></trkpt>
            </trkseg>
            </trk>
        </gpx>
        """
    }

    // MARK: What is read

    @Test("a photo waypoint beside a track comes back as a photograph")
    func readsPhotographBesideATrack() throws {
        let track = try GPXImport.track(in: Self.file(waypoint: nil))

        #expect(track.photographs.count == 1)
        let photograph = try #require(track.photographs.first)
        #expect(
            photograph.coordinate.latitude.isApproximatelyEqual(to: Self.photographLatitude, absoluteTolerance: 1e-9)
        )
        #expect(
            photograph.coordinate.longitude.isApproximatelyEqual(to: Self.photographLongitude, absoluteTolerance: 1e-9)
        )
    }

    /// The route is still the track's, which is the half `GPXExportTests`
    /// already pins from the other direction. Asserted again here because it
    /// is the thing this whole change could break.
    @Test("reading the waypoint leaves the route to the track")
    func leavesTheRouteAlone() throws {
        let track = try GPXImport.track(in: Self.file(waypoint: nil))

        #expect(track.route.count == 2)
        #expect(!track.route.contains { $0.latitude == Self.photographLatitude })
    }

    @Test("the photograph's time is the one the file gave it")
    func readsTheCaptureTime() throws {
        let track = try GPXImport.track(in: Self.file(waypoint: nil))

        let photograph = try #require(track.photographs.first)
        let expected = try #require(
            Date.ISO8601FormatStyle().parseStrategy.parse(Self.photographTime) as Date?
        )
        #expect(photograph.capturedAt == expected)
    }

    // MARK: What is not read

    /// The one that keeps the fallback honest. `GPXImport.track(from:)` reads
    /// `<wpt>` as track points for a file with no `<trk>` and no `<rte>`; a
    /// file like that must not then have the same elements read a second time
    /// as photographs.
    @Test("waypoints that are the file's only geometry are not also photographs")
    func ignoresWaypointsThatAreTheGeometry() throws {
        let onlyWaypoints = """
        <?xml version="1.0" encoding="UTF-8"?>
        <gpx version="1.1" creator="OpenHikesTests" xmlns="http://www.topografix.com/GPX/1/1">
            <wpt lat="47.6300" lon="12.8600">
                <time>2026-06-01T08:05:00Z</time>
                <name>\(GPXExport.photographName)</name>
                <sym>\(GPXExport.photographSymbol)</sym>
            </wpt>
            <wpt lat="47.6310" lon="12.8600">
                <time>2026-06-01T08:06:00Z</time>
                <name>\(GPXExport.photographName)</name>
                <sym>\(GPXExport.photographSymbol)</sym>
            </wpt>
        </gpx>
        """

        let track = try GPXImport.track(in: onlyWaypoints)

        #expect(track.route.count == 2)
        #expect(track.photographs.isEmpty)
    }

    @Test("a waypoint that is not marked as a photograph is left alone")
    func ignoresOtherWaypoints() throws {
        let track = try GPXImport.track(in: Self.file(waypoint: nil, name: "Summit", symbol: "Flag"))

        #expect(track.photographs.isEmpty)
        #expect(track.route.count == 2)
    }

    /// This app writes a time on every photograph, so one without is another
    /// app's, and a place like the rest of that app's waypoints.
    @Test("a photo waypoint with no time is a place", arguments: [nil, ""])
    func untimedPhotographIsAPlace(time: String?) throws {
        let track = try GPXImport.track(in: Self.file(waypoint: nil, name: "Eagle Rock", time: time))

        #expect(track.photographs.isEmpty)
        #expect(track.places.map(\.name) == ["Eagle Rock"])
        #expect(track.places.first?.symbol == nil)
    }

    /// The import has no date to give it, and *Photo* with its credit for a
    /// note is not a place anybody marked.
    @Test("our own photograph from before any plausible time is left out, not made a place")
    func aPhotographTooOldForATimeIsNotAPlace() throws {
        let track = try GPXImport.track(reimporting: GPXExport.Track(
            name: "Ridge",
            date: Date(timeIntervalSince1970: 1_700_000_000),
            route: [
                RouteCoordinate(latitude: 47.63, longitude: 12.86),
                RouteCoordinate(latitude: 47.64, longitude: 12.86),
            ],
            photographs: [
                GPXExport.Photograph(
                    coordinate: CLLocationCoordinate2D(latitude: 47.635, longitude: 12.86),
                    capturedAt: PlausibleTimestamp.earliest.addingTimeInterval(-1)
                ),
            ]
        ))

        #expect(track.photographs.isEmpty)
        #expect(track.places.isEmpty)
    }

    @Test("an untimed photo waypoint on no track is counted among those left out")
    func untimedPhotographOffEveryTrackIsCounted() throws {
        let contents = try GPXImport.contents(in: """
        <gpx version="1.1" creator="SomeoneElse" xmlns="http://www.topografix.com/GPX/1/1">
        <wpt lat="47.605" lon="12.98"><name>On the first</name><sym>Photo</sym></wpt>
        <wpt lat="46.0" lon="10.0"><name>On neither</name><sym>Photo</sym></wpt>
        <trk><trkseg><trkpt lat="47.60" lon="12.98"/><trkpt lat="47.61" lon="12.98"/></trkseg></trk>
        <trk><trkseg><trkpt lat="47.80" lon="12.90"/><trkpt lat="47.81" lon="12.90"/></trkseg></trk>
        </gpx>
        """)

        #expect(contents.tracks.map { $0.places.map(\.name) } == [["On the first"], []])
        #expect(contents.unplacedWaypoints == 1)
    }

    /// The same Web Mercator range check a track point gets. A photograph
    /// cannot be pinned somewhere a track point would have been refused.
    @Test("a photo waypoint outside the representable range is refused")
    func refusesAnUnprojectablePhotograph() throws {
        let unprojectable = """
            <wpt lat="89.9" lon="12.9100">
                <time>\(Self.photographTime)</time>
                <name>\(GPXExport.photographName)</name>
                <sym>\(GPXExport.photographSymbol)</sym>
            </wpt>
        """

        let track = try GPXImport.track(in: Self.file(waypoint: unprojectable))

        #expect(track.photographs.isEmpty)
    }

    // MARK: How it is recognised

    /// `<sym>` is the reading intended, but a reader that drops a symbol it
    /// has no glyph for and keeps the label must not cost the round trip.
    @Test("the name alone is enough when the symbol has been dropped")
    func recognizesByNameAlone() throws {
        let noSymbol = """
            <wpt lat="\(Self.photographLatitude)" lon="\(Self.photographLongitude)">
                <time>\(Self.photographTime)</time>
                <name>\(GPXExport.photographName)</name>
            </wpt>
        """

        let track = try GPXImport.track(in: Self.file(waypoint: noSymbol))

        #expect(track.photographs.count == 1)
    }

    @Test("the symbol alone is enough when the name has been dropped")
    func recognizesBySymbolAlone() throws {
        let noName = """
            <wpt lat="\(Self.photographLatitude)" lon="\(Self.photographLongitude)">
                <time>\(Self.photographTime)</time>
                <sym>\(GPXExport.photographSymbol)</sym>
            </wpt>
        """

        let track = try GPXImport.track(in: Self.file(waypoint: noName))

        #expect(track.photographs.count == 1)
    }

    /// A symbol name is a lookup key in somebody else's table rather than text
    /// this app wrote, so the comparison does not care about its case.
    @Test("recognition does not depend on the case the writer used")
    func recognizesRegardlessOfCase() throws {
        let track = try GPXImport.track(in: Self.file(waypoint: nil, name: "photo", symbol: "PHOTO"))

        #expect(track.photographs.count == 1)
    }

    // MARK: A place called Photo

    /// One of the eight place symbols is the file saying what the waypoint
    /// is, and a hiker may call a spring *Photo*, so the symbol outranks the
    /// name, a time or not (#1988).
    @Test("a place's symbol outranks a photograph's name")
    func placeSymbolOutranksThePhotographName() throws {
        let track = try GPXImport.track(in: Self.file(waypoint: nil, symbol: TrailPlaceSymbol.water.rawValue))

        #expect(track.photographs.isEmpty)
        #expect(track.places.count == 1)
        #expect(track.places.first?.symbol == .water)
        #expect(track.places.first?.name == GPXExport.photographName)
    }

    /// The name alone is a word anyone may give a place. It calls a waypoint
    /// a photograph only beside the capture time every photograph carries
    /// and no place this app writes does.
    @Test("a photograph's name with no symbol and no time is a place")
    func untimedPhotographNameIsAPlace() throws {
        let untimed = """
            <wpt lat="\(Self.photographLatitude)" lon="\(Self.photographLongitude)">
                <name>\(GPXExport.photographName)</name>
                <desc>Behind the hut</desc>
            </wpt>
        """

        let track = try GPXImport.track(in: Self.file(waypoint: untimed))

        #expect(track.photographs.isEmpty)
        #expect(track.places.count == 1)
        #expect(track.places.first?.note == "Behind the hut")
    }

    /// A reader that swapped our symbol for one of its own kept the name and
    /// the time, and that is still a photograph: only a symbol a place can
    /// claim outranks the name.
    @Test("a symbol this app does not know leaves the name to decide")
    func unknownSymbolLeavesTheNameToDecide() throws {
        let track = try GPXImport.track(in: Self.file(waypoint: nil, symbol: "Flag, Blue"))

        #expect(track.photographs.count == 1)
        #expect(track.places.isEmpty)
    }

    /// `GPXExport.photographName` is the exporting device's word, read back
    /// in the importing device's, so every language's word, written by a
    /// device in any language and read on a device in any other, is held to
    /// the rule the English one is, read out of the app's own tables.
    @Test("every language's word for a photograph names a place beside a place's symbol or with no time")
    func everyLanguagesWordFollowsTheRule() throws {
        let words = try Self.photographWords()
        #expect(words.contains { $0.word != GPXExport.photographSymbol }, "a word other than the symbol is asked")

        for file in words {
            for device in words {
                let pair = "\(file.language) file \(file.word), \(device.language) device \(device.word)"
                func isPhotograph(symbol: String?, isTimed: Bool) -> Bool {
                    GPXImport.isPhotograph(
                        symbol: symbol, name: file.word, isTimed: isTimed, photographName: device.word
                    )
                }
                let water = TrailPlaceSymbol.water.rawValue
                #expect(!isPhotograph(symbol: water, isTimed: false), "\(pair): a place")
                #expect(!isPhotograph(symbol: water, isTimed: true), "\(pair): a place with a time")
                #expect(!isPhotograph(symbol: nil, isTimed: false), "\(pair): a place of no kind")
                #expect(!isPhotograph(symbol: GPXExport.photographSymbol, isTimed: false), "\(pair): no time")
                #expect(isPhotograph(symbol: GPXExport.photographSymbol, isTimed: true), "\(pair): a photograph")
                // The name alone is a photograph only as one of the two words
                // the importing device reads: the symbol, or its own word.
                let isOneOfOurs = [GPXExport.photographSymbol, device.word].contains { word in
                    file.word.caseInsensitiveCompare(word) == .orderedSame
                }
                #expect(isPhotograph(symbol: nil, isTimed: true) == isOneOfOurs, "\(pair): the name and a time")
            }
        }
    }

    /// Each language's word for *Photo*, out of the app's own `.lproj`
    /// tables, as `MapStyleCardNameTests` reads the map names.
    private static func photographWords() throws -> [(language: String, word: String)] {
        try Bundle.main.localizations.filter { $0 != "Base" }.map { language in
            let path = try #require(Bundle.main.path(forResource: language, ofType: "lproj"), "\(language)")
            let bundle = try #require(Bundle(path: path))
            return (language, bundle.localizedString(forKey: "Photo", value: nil, table: nil))
        }
    }

    /// A file written in one language and read on a device in another: the
    /// name is not the importing device's word, so with no symbol it is a
    /// place, and a place's symbol outranks a word that is.
    @Test("a word another language writes is not a photograph without the symbol")
    func anotherLanguagesWordIsNotAPhotograph() {
        #expect(!GPXImport.isPhotograph(symbol: nil, name: "Foto", isTimed: true, photographName: "Photo"))
        #expect(!GPXImport.isPhotograph(symbol: nil, name: "Foto", isTimed: true, photographName: "Fotó"))
        #expect(!GPXImport.isPhotograph(symbol: "Water", name: "Photo", isTimed: true, photographName: "Foto"))
        #expect(GPXImport.isPhotograph(symbol: nil, name: "Foto", isTimed: true, photographName: "Foto"))
    }
}
