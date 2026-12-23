//
//  OverpassFileStoreFormatTests.swift
//  OpenHikesTests
//
//  What an Overpass cache makes of the files an update finds on the device.
//  Builds up to 1.8.1 filed the value under each cache's own word, and those
//  files are read until they expire.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import Testing

/// How an Overpass cache reads the files another build wrote.
@Suite("Overpass file store format")
struct OverpassFileStoreFormatTests {
    /// The words the values were filed under: a curated route's, a Commons
    /// page's, a square's and a place's.
    nonisolated private static let earlierKeys = ["trail", "page", "bytes", "place"]

    /// The directory and clock of one case.
    private final class Scratch {
        let directory = OverpassFileStoreTests.scratch()
        let clock: TestClock
        var store: OverpassFileStore<String> {
            OverpassFileStoreTests.store(in: directory, clock: clock)
        }

        init(at start: Date = TestClock().now) throws {
            clock = TestClock(start)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }

        deinit { try? FileManager.default.removeItem(at: directory) }

        func url(_ name: String) -> URL {
            directory.appendingPathComponent("\(name).json")
        }

        func holds(_ name: String) -> Bool {
            FileManager.default.fileExists(atPath: url(name).path)
        }

        /// Writes `text` down as the file called `name`, last used now.
        func lay(_ name: String, _ text: String) throws {
            try Data(text.utf8).write(to: url(name))
            try FileManager.default.setAttributes([.modificationDate: clock.now], ofItemAtPath: url(name).path)
        }

        /// The same, for a file fetched now that holds `value`, a piece of
        /// JSON, under `key`.
        func lay(_ name: String, under key: String, holding value: String = #""Kalte Quelle""#) throws {
            try lay(name, #"{"fetchedAt":\#(clock.now.timeIntervalSinceReferenceDate),"\#(key)":\#(value)}"#)
        }
    }

    /// Holds the property names, which are the file format: renaming one
    /// would empty every cache on the device.
    @Test("a file in today's form is read")
    func todaysFormIsRead() throws {
        let scratch = try Scratch()
        try scratch.lay("spring", under: "value")

        #expect(scratch.store.value(named: "spring") == "Kalte Quelle")
        #expect(OverpassFileStoreTests.offered(by: scratch.store) == ["Kalte Quelle"])
    }

    /// A square of a valley nobody opens again is never asked for by name, so
    /// no read can clear it.
    @Test("a file nothing has used for a lifetime goes at the next save")
    func anUnusedFileIsCleared() throws {
        let scratch = try Scratch()
        try scratch.lay("spring", under: "bytes")

        scratch.clock.advance(by: OverpassCache.lifetime - 1)
        scratch.store.save([(name: "hut", value: "Kärlingerhaus")])
        #expect(scratch.holds("spring"), "one that could still be trusted is not judged by its date")

        scratch.clock.advance(by: 2)
        scratch.store.save([(name: "bench", value: "Rastbank")])
        #expect(!scratch.holds("spring"))
        #expect(scratch.holds("hut"), "one used since stays")
    }

    /// Before the device's first unlock a file can be there and refuse to
    /// open, which says nothing about what it holds.
    @Test("a file that cannot be opened now is a miss, and stays")
    func aRefusedFileStays() throws {
        let scratch = try Scratch()
        scratch.store.save([(name: "spring", value: "Kalte Quelle")])
        let path = scratch.url("spring").path
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: path)

        #expect(scratch.store.value(named: "spring") == nil)
        #expect(OverpassFileStoreTests.offered(by: scratch.store).isEmpty)

        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
        #expect(scratch.store.value(named: "spring") == "Kalte Quelle")
    }

    /// The names installed builds use: under another one, what is on the
    /// device would be fetched again and the old folder never trimmed.
    @Test("every cache keeps its folder")
    func foldersKeepTheirNames() {
        let folders = [
            CuratedTrailStore.defaultDirectory(),
            CommonsPhotoStore.defaultDirectory(),
            TrailCellStore.defaultDirectory(),
            TrailPointStore.defaultDirectory(),
            PlaceSquareLibrary.defaultDirectory(),
            ElevationSquareLibrary.defaultDirectory(),
            HikingRouteSquares.defaultDirectory(),
        ]
        #expect(folders.map { $0?.lastPathComponent } == [
            "CuratedTrails", "CommonsPhotos", "TrailCells", "TrailPoints",
            "PlaceSquares", "ElevationSquares", "HikingRouteSquares",
        ])
        #expect(folders.allSatisfy { $0?.deletingLastPathComponent().path == URL.cachesDirectory.path })
    }
}

// MARK: - An earlier build's files

extension OverpassFileStoreFormatTests {
    /// Its thirty days are counted from when it was fetched, so a read may
    /// not make it younger.
    @Test("a file in an earlier form is read as it is, and expires when it would have", arguments: earlierKeys)
    func anEarlierFormIsRead(key: String) throws {
        let scratch = try Scratch()
        let fetchedAt = scratch.clock.now
        try scratch.lay("spring", under: key)
        let written = try Data(contentsOf: scratch.url("spring"))

        scratch.clock.advance(by: OverpassCache.lifetime - 1)
        scratch.store.save([(name: "hut", value: "Kärlingerhaus")])
        let entry = try #require(scratch.store.entry(named: "spring"), "a save clears none that is still good")
        #expect(entry.value == "Kalte Quelle")
        #expect(entry.fetchedAt == fetchedAt)
        #expect(OverpassFileStoreTests.offered(by: scratch.store).sorted() == ["Kalte Quelle", "Kärlingerhaus"])
        #expect(try Data(contentsOf: scratch.url("spring")) == written, "a read does not write")

        scratch.clock.advance(by: 2)
        #expect(OverpassFileStoreTests.offered(by: scratch.store) == ["Kärlingerhaus"])
        #expect(scratch.store.value(named: "spring") == nil)
        #expect(!scratch.holds("spring"), "an expired file is not kept")
    }

    @Test("a save writes over a file in an earlier form, in today's", arguments: earlierKeys)
    func anEarlierFormIsWrittenOver(key: String) throws {
        let scratch = try Scratch()
        try scratch.lay("spring", under: key)

        scratch.store.save([(name: "spring", value: "Warme Quelle")])

        #expect(scratch.store.value(named: "spring") == "Warme Quelle")
        let file = try JSONSerialization.jsonObject(with: Data(contentsOf: scratch.url("spring")))
        #expect(Set(try #require(file as? [String: Any]).keys) == ["fetchedAt", "value"])
    }

    /// The read a refused search falls back to opens every file, and would
    /// open these again at every refusal.
    @Test(
        "a file that holds something else is a miss by name and in a listing, and is deleted",
        arguments: ["other"] + earlierKeys + ["value"]
    )
    func aForeignFileIsDeleted(key: String) throws {
        let scratch = try Scratch()
        // A word no build used, or one of the store's own over another type.
        let value = key == "other" ? #""Kalte Quelle""# : "[1]"

        try scratch.lay("spring", under: key, holding: value)
        #expect(scratch.store.value(named: "spring") == nil)
        #expect(!scratch.holds("spring"))

        try scratch.lay("spring", under: key, holding: value)
        #expect(OverpassFileStoreTests.offered(by: scratch.store).isEmpty)
        #expect(!scratch.holds("spring"))
    }
}

// MARK: - Each store's own

/// Files as 1.8.1 laid them out, byte for byte, each read a day before it
/// expires and a day after.
extension OverpassFileStoreFormatTests {
    private static let day: TimeInterval = 24 * 60 * 60
    private static let fetchedSeconds: TimeInterval = 817_494_663.424847
    private static let fetchedAt = Date(timeIntervalSinceReferenceDate: fetchedSeconds)
    private static let area = CommunitySearchArea(
        coordinate: OverpassFileStoreTests.center,
        radiusMeters: OverpassFileStoreTests.radiusMeters
    )

    @Test("a route 1.8.1 kept is read")
    func aKeptRouteIsRead() throws {
        let scratch = try Scratch(at: Self.fetchedAt)
        try scratch.lay("relation-4811001", """
            {"fetchedAt":817494663.424847,"trail":{"relationID":4811001,\
            "box":{"west":12.988,"north":47.632,"east":12.992,"south":47.628},\
            "route":[{"latitude":47.628,"longitude":12.988},{"latitude":47.632,"longitude":12.992}],\
            "tags":{"type":"route","osmc:symbol":"yellow:white:yellow_L","route":"hiking"},"name":"Quellenweg"}}
            """)
        let store = CuratedTrailStore(directory: scratch.directory, clock: scratch.clock.read)
        let trail = CuratedTrail(
            relationID: 4_811_001,
            name: "Quellenweg",
            tags: ["type": "route", "osmc:symbol": "yellow:white:yellow_L", "route": "hiking"],
            box: CuratedTrailQuery.BoundingBox(south: 47.628, west: 12.988, north: 47.632, east: 12.992),
            route: [
                RouteCoordinate(latitude: 47.628, longitude: 12.988),
                RouteCoordinate(latitude: 47.632, longitude: 12.992),
            ]
        )

        scratch.clock.advance(by: OverpassCache.lifetime - Self.day)
        #expect(store.trail(of: 4_811_001) == trail)
        #expect(store.trails(near: Self.area, limit: 10) == [trail])

        scratch.clock.advance(by: 2 * Self.day)
        #expect(store.trail(of: 4_811_001) == nil)
    }

    @Test("a Commons page 1.8.1 kept is read, with its file and without")
    func aKeptPageIsRead() throws {
        let scratch = try Scratch(at: Self.fetchedAt)
        try scratch.lay("page-1", """
            {"fetchedAt":817494663.424847,"page":{"file":{\
            "thumbnailURL":"https:\\/\\/upload.wikimedia.org\\/thumb\\/1.jpg","credit":{"licence":{\
            "sourceURL":"https:\\/\\/commons.wikimedia.org\\/wiki\\/File:1.jpg","name":"CC BY-SA 3.0"},\
            "author":"Anna"},"capturedAt":503146853,"pageID":1},"latitude":47.63,"pageID":1,"longitude":12.99}}
            """)
        try scratch.lay("page-2", """
            {"page":{"latitude":47.631,"longitude":12.99,"pageID":2},"fetchedAt":817494663.424847}
            """)
        let store = CommonsPhotoStore(directory: scratch.directory, clock: scratch.clock.read)

        scratch.clock.advance(by: OverpassCache.lifetime - Self.day)
        let shown = try #require(store.page(1))
        #expect(shown.file?.thumbnailURL.absoluteString == "https://upload.wikimedia.org/thumb/1.jpg")
        #expect(shown.file?.credit.author == "Anna")
        #expect(shown.file?.credit.license.name == "CC BY-SA 3.0")
        #expect(shown.file?.capturedAt == Date(timeIntervalSinceReferenceDate: 503_146_853))
        let refused = try #require(store.page(2))
        #expect(refused.file == nil)
        #expect(store.pages(near: Self.area, limit: 10) == [shown, refused])

        scratch.clock.advance(by: 2 * Self.day)
        #expect(store.page(1) == nil)
        #expect(store.page(2) == nil)
    }

    /// The day hikes, the hiking-routes layer, the places and the heights all
    /// keep their squares through this one store.
    @Test("a square 1.8.1 kept is read, with when it was fetched, and an empty one too")
    func aKeptSquareIsRead() throws {
        let scratch = try Scratch(at: Self.fetchedAt)
        try scratch.lay("routes1_z7_36_46", #"{"bytes":"T0hSUwEABAEAAAA=","fetchedAt":817494663.424847}"#)
        try scratch.lay("elevation1_0_0", #"{"bytes":"","fetchedAt":817494663.424847}"#)
        let store = TrailCellStore(directory: scratch.directory, clock: scratch.clock.read)
        let square = Data([0x4F, 0x48, 0x52, 0x53, 1, 0, 4, 1, 0, 0, 0])

        scratch.clock.advance(by: OverpassCache.lifetime - Self.day)
        #expect(store.bytes(ofCellNamed: "routes1_z7_36_46") == square)
        #expect(store.cell(named: "routes1_z7_36_46")?.fetchedAt == Self.fetchedAt)
        #expect(store.bytes(ofCellNamed: "elevation1_0_0") == Data())

        scratch.clock.advance(by: 2 * Self.day)
        #expect(store.bytes(ofCellNamed: "routes1_z7_36_46") == nil)
    }

    @Test("a place 1.8.1 kept is read")
    func aKeptPlaceIsRead() throws {
        let scratch = try Scratch(at: Self.fetchedAt)
        try scratch.lay("node-1", """
            {"place":{"longitude":12.99,"id":"7C1D5E0A-3B0F-4B0E-9E52-0C7B1C9D2A11","symbol":"Water",\
            "latitude":47.63,"note":"","name":"Kalte Quelle","osm":{"elementType":"node","elementID":1,\
            "facts":[{"kind":"drinking_water","value":"yes"}],"wikidata":"Q42"}},"fetchedAt":817494663.424847}
            """)
        let store = TrailPointStore(directory: scratch.directory, clock: scratch.clock.read)
        let place = TrailPlace(
            latitude: 47.63,
            longitude: 12.99,
            name: "Kalte Quelle",
            symbol: .water,
            osm: TrailPlaceOSM(
                elementType: "node",
                elementID: 1,
                facts: [TrailPlaceFact(kind: .drinkingWater, value: "yes")],
                wikidata: "Q42"
            ),
            id: try #require(UUID(uuidString: "7C1D5E0A-3B0F-4B0E-9E52-0C7B1C9D2A11"))
        )

        scratch.clock.advance(by: OverpassCache.lifetime - Self.day)
        #expect(store.places(near: Self.area, showing: [.water], limit: 10) == [place])

        scratch.clock.advance(by: 2 * Self.day)
        #expect(store.places(near: Self.area, showing: [.water], limit: 10).isEmpty)
    }
}
