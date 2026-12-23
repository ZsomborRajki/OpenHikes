//
//  TrailBasemapFinitenessTests.swift
//  OpenHikesSharedTests
//
//  What `UnitMercatorRect`'s two failable initializers do with a number that
//  isn't one. They refuse exactly what isn't finite: any tighter, and a trail
//  at a high latitude or past the antimeridian loses its basemap.
//

import Foundation
@testable import OpenHikesShared
import Testing

@Suite("Trail basemap finiteness")
struct TrailBasemapFinitenessTests {
    static let trail: [SharedTrailSnapshot.CodableCoordinate] = [
        .init(latitude: 47.6205, longitude: 12.8492),
        .init(latitude: 47.6231, longitude: 12.8544),
        .init(latitude: 47.6198, longitude: 12.8601),
        .init(latitude: 47.6250, longitude: 12.8628),
    ]

    static let nonFinite: [(name: String, value: Double)] = [
        ("nan", .nan),
        ("signalingNaN", .signalingNaN),
        ("+infinity", .infinity),
        ("-infinity", -.infinity),
    ]

    /// Strange but real, or at least arithmetically answerable.
    static let extremeShapes: [(name: String, coordinates: [SharedTrailSnapshot.CodableCoordinate])] = [
        ("the north pole", [
            .init(latitude: 90, longitude: 0),
            .init(latitude: 89.5, longitude: 10),
        ]),
        ("past both poles", [
            .init(latitude: 91, longitude: 0),
            .init(latitude: -91, longitude: 0),
        ]),
        ("across the antimeridian", [
            .init(latitude: 66, longitude: 179.9),
            .init(latitude: 66, longitude: -179.9),
        ]),
        ("past the antimeridian", [
            .init(latitude: 47.6, longitude: 181),
            .init(latitude: 47.6, longitude: -181),
        ]),
        ("huge but finite", [
            .init(latitude: 1e300, longitude: 1e300),
            .init(latitude: -1e300, longitude: -1e300),
        ]),
        ("signed zero", [
            .init(latitude: -0.0, longitude: -0.0),
            .init(latitude: 0.0, longitude: 0.0),
        ]),
        ("every point identical", [
            .init(latitude: 47.62, longitude: 12.85),
            .init(latitude: 47.62, longitude: 12.85),
        ]),
    ]

    static let imageSide = 320.0

    enum Axis: String, CaseIterable {
        case latitude = "latitude"
        case longitude = "longitude"

        func poisoning(
            _ coordinate: SharedTrailSnapshot.CodableCoordinate,
            with value: Double
        ) -> SharedTrailSnapshot.CodableCoordinate {
            switch self {
            case .latitude: .init(latitude: value, longitude: coordinate.longitude)
            case .longitude: .init(latitude: coordinate.latitude, longitude: value)
            }
        }
    }

    enum Field: String, CaseIterable {
        case latitude = "latitude"
        case longitude = "longitude"
        case x = "x"
        case y = "y"

        func poisoning(
            _ point: UnitMercatorRect.ImageReferencePoint,
            with value: Double
        ) -> UnitMercatorRect.ImageReferencePoint {
            var poisoned = point
            switch self {
            case .latitude: poisoned.latitude = value
            case .longitude: poisoned.longitude = value
            case .x: poisoned.x = value
            case .y: poisoned.y = value
            }
            return poisoned
        }
    }

    enum Dimension: String, CaseIterable {
        case width = "width"
        case height = "height"
    }

    /// Opposite corners of a square snapshot.
    static func referencePoints() -> [UnitMercatorRect.ImageReferencePoint] {
        [
            .init(latitude: 47.63, longitude: 12.84, x: 0, y: 0),
            .init(latitude: 47.61, longitude: 12.87, x: imageSide, y: imageSide),
        ]
    }

    // MARK: Why a refusal and not a rect

    /// The premise of every refusal below. The render pipeline asks `==` for
    /// the request already in flight and `isEquivalent(to:)` for whether the
    /// images on disk still frame the trail, so a rect not equal to itself
    /// never settles.
    @Test("a rect that isn't finite can't even recognize itself")
    func aNonFiniteRectIsUnrecognizable() {
        let broken = UnitMercatorRect(originX: .nan, originY: 0, width: 1, height: 1)

        #expect(!broken.isFinite)
        // Comparing a value with itself is the assertion, not a slip.
        // swiftlint:disable:next identical_operands
        #expect(broken != broken)
        #expect(!broken.isEquivalent(to: broken))
    }

    /// The control: one that always returned `nil` would pass the rest.
    @Test("ordinary input still produces a rect, and a finite one")
    func ordinaryInputIsUntouched() throws {
        let bounded = try #require(UnitMercatorRect(bounding: Self.trail))
        #expect(bounded.isFinite)
        #expect(bounded.width > 0)
        #expect(bounded.height > 0)

        let points = Self.referencePoints()
        let measured = try #require(UnitMercatorRect(
            imageWidth: Self.imageSide,
            imageHeight: Self.imageSide,
            points[0],
            points[1]
        ))
        #expect(measured.isFinite)
        #expect(measured.width > 0)
        #expect(measured.height > 0)
    }
}

// MARK: - Bounding a trail

extension TrailBasemapFinitenessTests {
    /// At every index, because position changed the answer: `min` and `max`
    /// return their first argument when the comparison is false, so a `.nan`
    /// past index 0 was silently dropped, and the box came out finite round a
    /// line with a hole in it. Only at index 0 did it poison the rect.
    @Test(
        "a coordinate that isn't a number has no bounding box",
        arguments: nonFinite, Axis.allCases
    )
    func nonFiniteCoordinateIsRefused(spelling: (name: String, value: Double), axis: Axis) {
        for index in Self.trail.indices {
            var trail = Self.trail
            trail[index] = axis.poisoning(trail[index], with: spelling.value)

            #expect(
                UnitMercatorRect(bounding: trail) == nil,
                "\(spelling.name) \(axis.rawValue) at index \(index) still produced a box"
            )
        }
    }

    @Test("a trail with no usable coordinate at all has no bounding box")
    func entirelyNonFiniteTrailIsRefused() {
        let nowhere = Array(
            repeating: SharedTrailSnapshot.CodableCoordinate(latitude: .nan, longitude: .nan),
            count: Self.trail.count
        )
        #expect(UnitMercatorRect(bounding: nowhere) == nil)
        #expect(UnitMercatorRect(bounding: []) == nil)
    }

    /// A latitude past Mercator's limit is clamped, and a longitude past ±180
    /// is cyclic. A check by `Mercator.isRepresentable` would leave each of
    /// these without a basemap.
    @Test("extreme but finite coordinates still get a box", arguments: extremeShapes)
    func extremeFiniteCoordinatesAreAccepted(
        shape: (name: String, coordinates: [SharedTrailSnapshot.CodableCoordinate])
    ) throws {
        let rect = try #require(
            UnitMercatorRect(bounding: shape.coordinates),
            Comment(rawValue: "\(shape.name) was refused a bounding box")
        )
        #expect(rect.isFinite, Comment(rawValue: "\(shape.name) produced a rect that isn't finite"))
    }
}

// MARK: - Measuring a finished snapshot

extension TrailBasemapFinitenessTests {
    /// Why the arguments are checked and not only the result: `Mercator` clamps
    /// an infinite latitude into a rect that is finite and wrong, and an
    /// infinite `x` divides out to a finite rect of zero width.
    @Test("a reference point that isn't a number is refused", arguments: nonFinite, Field.allCases)
    func nonFiniteReferencePointIsRefused(spelling: (name: String, value: Double), field: Field) {
        for whichPoint in Self.referencePoints().indices {
            var points = Self.referencePoints()
            points[whichPoint] = field.poisoning(points[whichPoint], with: spelling.value)

            #expect(
                UnitMercatorRect(
                    imageWidth: Self.imageSide,
                    imageHeight: Self.imageSide,
                    points[0],
                    points[1]
                ) == nil,
                "\(spelling.name) \(field.rawValue) on point \(whichPoint) still produced a rect"
            )
        }
    }

    @Test("an image size that isn't a number is refused", arguments: nonFinite, Dimension.allCases)
    func nonFiniteImageSizeIsRefused(spelling: (name: String, value: Double), dimension: Dimension) {
        let points = Self.referencePoints()

        #expect(
            UnitMercatorRect(
                imageWidth: dimension == .width ? spelling.value : Self.imageSide,
                imageHeight: dimension == .height ? spelling.value : Self.imageSide,
                points[0],
                points[1]
            ) == nil,
            "\(spelling.name) \(dimension.rawValue) still produced a rect"
        )
    }

    /// Why the result is checked and not only the arguments: the scale is a
    /// ratio, so finite inputs can overflow.
    @Test("a scale that overflows on the way out is refused")
    func overflowingScaleIsRefused() {
        // Fifteen turns east of the antimeridian across two image points: a
        // per-point scale of 7.75 worlds, which the widest finite image width
        // multiplies past `Double`'s ceiling.
        let farEast = 5400.0
        #expect(UnitMercatorRect(
            imageWidth: .greatestFiniteMagnitude,
            imageHeight: Self.imageSide,
            .init(latitude: 47.63, longitude: -180, x: 0, y: 0),
            .init(latitude: 47.61, longitude: farEast, x: 2, y: 2)
        ) == nil)
    }
}
