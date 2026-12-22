//
//  PackedPositionTests.swift
//  OpenHikesTests
//
//  Where the squares' points stop being on the Earth: the one check every
//  file that holds coordinates is read through.
//

import Foundation
@testable import OpenHikes
import Testing

@Suite("Packed position")
struct PackedPositionTests {
    nonisolated private static let unitsPerDegree: Int32 = 1_000_000
    nonisolated private static let pole: Int64 = 90_000_000
    nonisolated private static let antimeridian: Int64 = 180_000_000
    nonisolated private static let latitudesOffTheEarth: [Int64] = [pole + 1, -pole - 1, .max, .min]
    nonisolated private static let longitudesOffTheEarth: [Int64] = [antimeridian + 1, -antimeridian - 1, .max, .min]

    /// The point one step from where a file starts, which is 0, 0.
    private static func point(latitude: Int64, longitude: Int64) throws -> [Int32] {
        var writer = PackedWriter()
        writer.write(step: latitude)
        writer.write(step: longitude)
        var reader = PackedReader(bytes: writer.bytes)
        var position = PackedPosition(unitsPerDegree: unitsPerDegree)
        let point = try position.step(&reader)
        return [point.latitude, point.longitude]
    }

    @Test("the poles and the antimeridian are on the Earth", arguments: [pole, -pole], [antimeridian, -antimeridian])
    func theEdgesAreOnTheEarth(latitude: Int64, longitude: Int64) throws {
        #expect(try Self.point(latitude: latitude, longitude: longitude) == [Int32(latitude), Int32(longitude)])
    }

    @Test("a point past a pole is refused, however far past", arguments: latitudesOffTheEarth)
    func pastAPole(latitude: Int64) {
        #expect(throws: PackedFileError.corrupt) { try Self.point(latitude: latitude, longitude: 0) }
    }

    @Test("a point past the antimeridian is refused, however far past", arguments: longitudesOffTheEarth)
    func pastTheAntimeridian(longitude: Int64) {
        #expect(throws: PackedFileError.corrupt) { try Self.point(latitude: 0, longitude: longitude) }
    }

    @Test("a step that wraps past the largest number there is does not stop the app")
    func aWrappingStep() throws {
        var writer = PackedWriter()
        for step in [1, 1, Int64.max, 0] { writer.write(step: step) }
        var reader = PackedReader(bytes: writer.bytes)
        var position = PackedPosition(unitsPerDegree: Self.unitsPerDegree)
        _ = try position.step(&reader)

        #expect(throws: PackedFileError.corrupt) { try position.step(&reader) }
    }
}
