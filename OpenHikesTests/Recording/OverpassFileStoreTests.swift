//
//  OverpassFileStoreTests.swift
//  OpenHikesTests
//
//  Which file of an Overpass cache goes when its directory is full, and what
//  the directory makes of a file that is not one of its own: the staged half
//  of an `.atomic` write.
//
//  On iOS 27 and macOS, `Data.write(to:options: .atomic)` stages its bytes in
//  a sibling named `<name>.sb-<hex>-<random>` and then renames it into place,
//  and that sibling is not hidden. A listing taken while a save is under way
//  sees it, and one taken after a save was killed before its rename sees it
//  for good. Neither moment can be reached on cue from a real write, so a case
//  lays the sibling down by hand, named the way the system names it, and dates
//  it on the clock the store is given.
//
//  The store is driven directly, with a ceiling of a few files, because what
//  is asserted is shared by every store built on it.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import Testing

// The body holds only fixtures; every test is in one of the extensions below.
// A caseless enum is what `convenience_type` normally asks for and is not
// available here — Swift Testing attaches a suite to a type it can
// instantiate.
// swiftlint:disable convenience_type
/// What an Overpass cache's directory keeps, and what it drops.
@Suite("Overpass file store")
struct OverpassFileStoreTests {
    static let center = CLLocationCoordinate2D(latitude: 47.63, longitude: 12.99)
    static let radiusMeters: Double = 1000
    /// What the system appends to a file's name while it stages a write of it.
    static let stagingSuffix = ".sb-5f3e2a1c-Qx7Lm2"

    static func store(
        in directory: URL,
        clock: TestClock,
        keeping maximumFiles: Int = 10
    ) -> OverpassFileStore<String> {
        OverpassFileStore(directory: directory, maximumFiles: maximumFiles, clock: clock.read)
    }

    /// Lays a whole copy of `name`'s file down beside it, under the name an
    /// `.atomic` write stages it as, last written at `date`.
    @discardableResult static func stage(_ name: String, in directory: URL, at date: Date) throws -> URL {
        let file = directory.appendingPathComponent("\(name).json")
        let staged = directory.appendingPathComponent("\(name).json\(stagingSuffix)")
        try FileManager.default.copyItem(at: file, to: staged)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: staged.path)
        return staged
    }

    /// Every stored value within reach of ``center``, where each stands: all
    /// of them there but `distant`, which is a degree to the north.
    static func offered(by store: OverpassFileStore<String>, apartFrom distant: String? = nil) -> [String] {
        let here = center
        let elsewhere = CLLocationCoordinate2D(latitude: here.latitude + 1, longitude: here.longitude)
        return store.values(
            near: CommunitySearchArea(coordinate: here, radiusMeters: radiusMeters),
            limit: 10
        ) { $0 == distant ? elsewhere : here }
    }

    /// When the file called `name` was last used.
    static func lastUse(of name: String, in directory: URL) throws -> Date {
        let path = directory.appendingPathComponent("\(name).json").path
        return try #require(FileManager.default.attributesOfItem(atPath: path)[.modificationDate] as? Date)
    }
}
// swiftlint:enable convenience_type

// MARK: - Reading

extension OverpassFileStoreTests {
    /// A whole file staged and not yet renamed decodes as well as the one it
    /// is about to replace, so a listing that opened it would hand the same
    /// value back twice.
    @Test("a staged copy of a file is not offered beside it")
    func aStagedCopyIsNotOffered() throws {
        let directory = Scratch.path()
        let clock = TestClock()
        let store = Self.store(in: directory, clock: clock)
        store.save([(name: "spring", value: "Kalte Quelle")])
        try Self.stage("spring", in: directory, at: clock.now)

        #expect(Self.offered(by: store) == ["Kalte Quelle"])
    }

    /// The circle beside the rectangle is CloudKit's, and at a valley's zoom it
    /// reaches well past the screen.
    @Test("a listing of the map on screen offers only what stands on it")
    func aVisibleAreaKeepsToItsRectangle() {
        let store = Self.store(in: Scratch.path(), clock: TestClock())
        store.save([(name: "spring", value: "Kalte Quelle"), (name: "hut", value: "Kärlingerhaus")])
        let here = Self.center
        // Four kilometers south: in the circle, and off the map.
        let offScreen = CLLocationCoordinate2D(latitude: here.latitude - 0.036, longitude: here.longitude)
        let visible = CommunitySearchArea(
            coordinate: here,
            radiusMeters: CommunityQueryPolicy.minimumRadiusMeters,
            visibleSpan: CommunitySearchArea.Span(latitudeDelta: 0.044, longitudeDelta: 0.0665)
        )

        let offered = store.values(near: visible, limit: 10) { $0 == "Kärlingerhaus" ? offScreen : here }

        #expect(offered == ["Kalte Quelle"])
    }
}

// MARK: - The trim

extension OverpassFileStoreTests {
    @Test("past the ceiling, the file used longest ago goes, and one read since stays")
    func theLeastRecentlyUsedGoes() {
        let clock = TestClock()
        let store = Self.store(in: Scratch.path(), clock: clock, keeping: 2)
        store.save([(name: "spring", value: "Kalte Quelle")])
        clock.advance(by: 1)
        store.save([(name: "hut", value: "Kärlingerhaus")])
        clock.advance(by: 1)
        #expect(store.value(named: "spring") == "Kalte Quelle")

        clock.advance(by: 1)
        store.save([(name: "bench", value: "Rastbank")])

        #expect(store.value(named: "hut") == nil, "written later, and used longer ago")
        #expect(store.value(named: "spring") == "Kalte Quelle")
        #expect(store.value(named: "bench") == "Rastbank")
    }

    /// A listing reads every file. Stamping them all as used would leave the
    /// trim no order to go by.
    @Test("a listing keeps the files it offers from the trim, and not the ones it leaves out")
    func onlyWhatIsOfferedCountsAsUsed() throws {
        let directory = Scratch.path()
        let clock = TestClock()
        let store = Self.store(in: directory, clock: clock, keeping: 2)
        store.save([(name: "spring", value: "Kalte Quelle")])
        clock.advance(by: 1)
        store.save([(name: "hut", value: "Kärlingerhaus")])
        let written = try Self.lastUse(of: "hut", in: directory)
        clock.advance(by: 1)

        #expect(Self.offered(by: store, apartFrom: "Kärlingerhaus") == ["Kalte Quelle"])
        #expect(try Self.lastUse(of: "hut", in: directory) == written)

        clock.advance(by: 1)
        store.save([(name: "bench", value: "Rastbank")])

        #expect(store.value(named: "spring") == "Kalte Quelle")
        #expect(store.value(named: "hut") == nil)
    }

    /// The ceiling is a number of stored answers. Counting a staged file
    /// toward it, a directory holding exactly as many as it may would drop
    /// the oldest of them on a save that added nothing.
    @Test("a staged file does not count toward the ceiling")
    func aStagedFileIsNotCounted() throws {
        let directory = Scratch.path()
        let clock = TestClock()
        let store = Self.store(in: directory, clock: clock, keeping: 2)
        store.save([(name: "spring", value: "Kalte Quelle")])
        clock.advance(by: 1)
        store.save([(name: "hut", value: "Kärlingerhaus")])
        clock.advance(by: 1)
        try Self.stage("hut", in: directory, at: clock.now)

        clock.advance(by: 1)
        store.save([(name: "hut", value: "Kärlingerhaus")])

        #expect(store.value(named: "spring") == "Kalte Quelle", "two answers fit a ceiling of two")
    }

    /// A save killed between its write and its rename leaves the staged file
    /// behind for good, and nothing that reads the store would ever open it
    /// again. One written a moment ago may still be renamed into place, so
    /// it stays: what tells the two apart is how long ago each was written.
    @Test("a staged file a killed save left goes at the next save, and a fresh one stays")
    func aLeftoverStagedFileIsSwept() throws {
        let directory = Scratch.path()
        let clock = TestClock()
        let store = Self.store(in: directory, clock: clock)
        store.save([(name: "spring", value: "Kalte Quelle"), (name: "hut", value: "Kärlingerhaus")])
        let leftover = try Self.stage("spring", in: directory, at: clock.now)
        clock.advance(by: OverpassCache.stagedWriteLifetime + 1)
        let inFlight = try Self.stage("hut", in: directory, at: clock.now)

        store.save([(name: "bench", value: "Rastbank")])

        #expect(!FileManager.default.fileExists(atPath: leftover.path), "the leftover is deleted")
        #expect(FileManager.default.fileExists(atPath: inFlight.path), "a write still under way is not")
        #expect(Self.offered(by: store).sorted() == ["Kalte Quelle", "Kärlingerhaus", "Rastbank"])
    }
}
