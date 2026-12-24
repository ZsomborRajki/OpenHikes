//
//  KeptSquareFilesTests.swift
//  OpenHikesTests
//
//  What each library makes of the squares an installed build left on the
//  device. The files are written out here and the figures spelled again, so
//  that a change to either is seen. ``OverpassFileStoreFormatTests`` holds the
//  names of the folders.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import Testing

@Suite("Kept square files")
struct KeptSquareFilesTests {
    /// A set of squares that is kept on the device, and one square of it as
    /// 1.8.1 had it, byte for byte.
    enum KeptSet: CaseIterable {
        case elevation
        case places
        case routes
        case trails

        var square: String {
            switch self {
            case .elevation: "elevation1_339_1543"
            case .places: "places1_137_192"
            case .routes: "routes1_z14_550_771"
            case .trails: "trails1_550_771"
            }
        }

        var base64: String {
            switch self {
            // Level ground at 700 m.
            case .elevation:
                "T0hFTAEBjNwY7coxCQAACAAwQexsPpMZwV+2e5OTHQ" + String(repeating: "A", count: 260)
                    + "D/1RU" + String(repeating: "A", count: 261) + "Hlg="

            case .places: "T0hQUwIAI8CEPQIHbmF0dXJhbAZzcHJpbmcBAASg4rMtoL6lDAAAAQAB"
            case .routes: "T0hSUwEAKsCEPQIHbmV0d29yawNud24BxKQCAQABAQMBAAKA1a0tgISuDODUA+DUAw=="

            case .trails:
                "T0hUQwEAOMCEPQUEbmFtZQlXZXN0IExvb3AFcm91dGUGaGlraW5nAAFCAgABAgMBBALA/rQtwPicDIB9oJwB"
            }
        }

        /// Whether the set's library, launched anew over `directory`, answers
        /// with what the square holds rather than with an empty one.
        func isRead(from directory: URL, server: StubTrailCellDatabase, clock: TestClock) async throws -> Bool {
            switch self {
            case .elevation:
                let library = ElevationSquareLibrary(server: server, directory: directory, clock: clock.read)
                let heights = try await library.heights(at: [ElevationSquareLibraryTests.point(row: 5.5, column: 5.5)])
                return ElevationSquareLibraryTests.agree(heights, [700])

            case .places:
                let library = PlaceSquareLibrary(server: server, directory: directory, clock: clock.read)
                let answer = try await library.places(
                    in: [PlaceSquareLibraryTests.valley],
                    showing: PlaceSquareLibraryTests.everything
                )
                return PlaceSquareLibraryTests.offered(answer) == [2]

            case .routes:
                let library = HikingRouteSquaresTests.library(server, directory: directory, clock: clock.read)
                await HikingRouteSquaresTests.bringIn([HikingRouteSquaresTests.square], from: library)
                return library.drawable([HikingRouteSquaresTests.square]).first?.lines.count == 1

            case .trails:
                let library = TrailCellLibraryTests.makeLibrary(server, directory: directory, clock: clock)
                let answer = try await library.trails(
                    in: [TrailCellBounds(south: 47.598, west: 12.8, north: 47.642, east: 12.84)],
                    nearest: CLLocationCoordinate2D(latitude: 47.62, longitude: 12.82),
                    limit: 10
                )
                return TrailCellLibraryTests.offered(answer) == [33]
            }
        }
    }

    /// Writes `text` down as the square called `name`, last used at `date`.
    nonisolated private static func lay(_ name: String, _ text: String, in directory: URL, usedAt date: Date) throws {
        let url = directory.appendingPathComponent("\(name).json")
        try Data(text.utf8).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
    }

    /// Builds up to 1.8.1 filed the square under `bytes`, later ones under
    /// `value`.
    @Test(
        "a square an installed build kept is read for thirty days, and then asked for again",
        arguments: KeptSet.allCases, ["bytes", "value"]
    )
    func aKeptSquareIsRead(set: KeptSet, key: String) async throws {
        let directory = try Scratch.folder()
        let clock = TestClock()
        let square = set.base64.replacing("/", with: #"\/"#)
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
        try await offMain {
            for age in 1...number {
                try Self.lay("\(age)", "{}", in: directory, usedAt: clock.now.addingTimeInterval(-Double(age)))
            }
        }
        let bytes = try #require(Data(base64Encoded: set.base64))
        let server = StubTrailCellDatabase(cells: [set.square: .found(bytes)])

        #expect(try await set.isRead(from: directory, server: server, clock: clock))

        let kept = try await offMain { try Set(FileManager.default.contentsOfDirectory(atPath: directory.path)) }
        #expect(kept.count == number)
        #expect(kept.contains("\(set.square).json"))
        #expect(!kept.contains("\(number).json"))
    }
}
