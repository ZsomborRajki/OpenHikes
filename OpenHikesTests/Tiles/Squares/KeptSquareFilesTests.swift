//
//  KeptSquareFilesTests.swift
//  OpenHikesTests
//
//  What each library makes of the squares another build left on the device.
//  The files are written out here and the figures spelled again, so that a
//  change to either is seen. ``OverpassFileStoreFormatTests`` holds the names
//  of the folders.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import Testing

@Suite("Kept square files")
struct KeptSquareFilesTests {
    /// A set of squares that is kept on the device, and one square of it.
    enum KeptSet: CaseIterable {
        case elevation
        case places
        case routes
        case trails

        var square: String {
            switch self {
            case .elevation: ElevationSquareLibraryTests.alpsName
            case .places: PlaceSquareLibraryTests.valleySquare
            case .routes: HikingRouteSquaresTests.name(HikingRouteSquaresTests.square)
            case .trails: TrailCellLibraryTests.westSquare
            }
        }

        var bytes: Data {
            switch self {
            case .elevation: ElevationSquareLibraryTests.plane().encoded()
            case .places: PlaceSquareFile(places: [PlaceSquareLibraryTests.spring]).encoded()
            case .routes: HikingRouteSquaresTests.file.encoded()
            case .trails: TrailCellFile(relations: [Self.trail]).encoded()
            }
        }

        /// In the western square.
        private static let trail = TrailCellFixture.relation(
            33,
            name: "West Loop",
            from: TrailCellFixture.point(47.62, 12.82),
            to: TrailCellFixture.point(47.628, 12.83)
        )

        /// Whether the set's library, launched anew over `directory`, answers with
        /// what ``bytes`` holds rather than with an empty square.
        func isRead(from directory: URL, server: StubTrailCellDatabase, clock: TestClock) async throws -> Bool {
            switch self {
            case .elevation:
                let library = ElevationSquareLibrary(server: server, directory: directory, clock: clock.read)
                return try await library.heights(at: [ElevationSquareLibraryTests.point(row: 5.5, column: 5.5)]) != [0]

            case .places:
                let library = PlaceSquareLibrary(server: server, directory: directory, clock: clock.read)
                let answer = try await library.places(
                    in: [PlaceSquareLibraryTests.valley],
                    showing: PlaceSquareLibraryTests.everything
                )
                return PlaceSquareLibraryTests.offered(answer) == [PlaceSquareLibraryTests.spring.id]

            case .routes:
                let library = HikingRouteSquaresTests.library(server, directory: directory, clock: clock.read)
                await HikingRouteSquaresTests.bringIn([HikingRouteSquaresTests.square], from: library)
                return library.drawable([HikingRouteSquaresTests.square]).first?.lines.isEmpty == false

            case .trails:
                let library = TrailCellLibraryTests.makeLibrary(server, directory: directory, clock: clock)
                let answer = try await library.trails(
                    in: [TrailCellBounds(south: 47.598, west: 12.8, north: 47.642, east: 12.84)],
                    nearest: CLLocationCoordinate2D(latitude: 47.62, longitude: 12.82),
                    limit: 10
                )
                return TrailCellLibraryTests.offered(answer) == [Self.trail.id]
            }
        }
    }

    /// Writes `text` down as the square called `name`, last used at `date`.
    private static func lay(_ name: String, _ text: String, in directory: URL, usedAt date: Date) throws {
        let url = directory.appendingPathComponent("\(name).json")
        try Data(text.utf8).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
    }

    /// Builds up to 1.8.1 filed the square under `bytes`, later ones under
    /// `value`.
    @Test(
        "a square another build kept is read for thirty days, and then asked for again",
        arguments: KeptSet.allCases, ["bytes", "value"]
    )
    func aKeptSquareIsRead(set: KeptSet, key: String) async throws {
        let directory = try Scratch.folder()
        let clock = TestClock()
        let square = set.bytes.base64EncodedString().replacing("/", with: #"\/"#)
        let file = #"{"\#(key)":"\#(square)","fetchedAt":\#(clock.now.timeIntervalSinceReferenceDate)}"#
        try Self.lay(set.square, file, in: directory, usedAt: clock.now)
        let server = StubTrailCellDatabase()

        clock.advance(by: 30 * 24 * 60 * 60)
        #expect(try await set.isRead(from: directory, server: server, clock: clock))
        #expect(!server.requests.joined().contains(set.square))

        clock.advance(by: 1)
        #expect(try await !set.isRead(from: directory, server: server, clock: clock))
        #expect(server.requests.joined().contains(set.square))
    }

    @Test(
        "a full folder stays at its set's number of squares, and lets the one used longest ago go",
        arguments: zip(KeptSet.allCases, [512, 100, 600, 500])
    )
    func aFullFolderStaysAtItsNumber(set: KeptSet, number: Int) async throws {
        let directory = try Scratch.folder()
        let clock = TestClock()
        for age in 1...number {
            let used = clock.now.addingTimeInterval(-Double(age))
            try Self.lay("\(age)", "{}", in: directory, usedAt: used)
        }
        let server = StubTrailCellDatabase(cells: [set.square: .found(set.bytes)])

        #expect(try await set.isRead(from: directory, server: server, clock: clock))

        let kept = try Set(FileManager.default.contentsOfDirectory(atPath: directory.path))
        #expect(kept.count == number)
        #expect(kept.contains("\(set.square).json"))
        #expect(!kept.contains("\(number).json"))
    }
}
