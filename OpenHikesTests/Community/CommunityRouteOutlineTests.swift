//
//  CommunityRouteOutlineTests.swift
//  OpenHikesTests
//
//  An outline is read off a field in a **public** database and drawn without
//  anybody looking at it first, so the malformed cases are the contract.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import RealModule
import Testing

@Suite("Community route outline")
struct CommunityRouteOutlineTests {
    private static let startLatitude = 47.63
    private static let startLongitude = 12.86
    /// About 111 m of latitude, past the simplification tolerance, so that no
    /// thinning may drop a point placed with it.
    private static let step = 0.001
    /// What five decimal places allow: about a meter.
    private static let precisionTolerance = 0.00002

    /// A line heading north-east, `count` points long.
    private static func route(_ count: Int) -> [RouteCoordinate] {
        (0..<count).map { index in
            RouteCoordinate(
                latitude: startLatitude + Double(index) * step,
                longitude: startLongitude + Double(index) * step,
                elevation: Double(index),
                timestamp: Date(timeIntervalSince1970: TimeInterval(index))
            )
        }
    }

    /// Meter-spaced points along a trail that climbs, wanders and switchbacks,
    /// with GPS noise on top of all three.
    ///
    /// The noise and the several scales are there so that the simplifier has
    /// work. On a line without them it drops to two points in one pass, and
    /// the size assertions below would measure nothing. This one takes seven passes
    /// of ``CommunityRouteOutline/simplified(_:maximumPoints:)`` and ends at
    /// 107 points.
    ///
    /// The noise is hashed from the index and not random, so that a failure
    /// can be repeated.
    private static func denseRoute(_ count: Int) -> [RouteCoordinate] {
        var latitude = startLatitude
        var longitude = startLongitude
        return (0..<count).map { index in
            let sample = Double(index)
            latitude += climbPerFix + sin(sample / climbPeriod) * climbVariation
            longitude += sin(sample / wanderPeriod) * wanderAmplitude
                + sin(sample / bendPeriod) * bendAmplitude
                + sin(sample / switchbackPeriod) * switchbackAmplitude
            return RouteCoordinate(
                latitude: latitude + jitter(index, salt: 1) * noiseLatitude,
                longitude: longitude + jitter(index, salt: 2) * noiseLongitude
            )
        }
    }

    /// About a metre of northward progress per fix, varying over a long climb.
    private static let climbPerFix = 0.0000090
    private static let climbVariation = 0.0000030
    private static let climbPeriod = 900.0
    /// The valley the trail follows, and a shorter bend inside it.
    private static let wanderAmplitude = 0.0000110
    private static let wanderPeriod = 450.0
    private static let bendAmplitude = 0.0000040
    private static let bendPeriod = 130.0
    /// The switchbacks, ±30 m every 140-odd fixes, which thin gradually as the
    /// tolerance doubles.
    private static let switchbackAmplitude = 0.00040
    private static let switchbackPeriod = 45.0
    /// GPS noise, about two metres either way.
    private static let noiseLatitude = 0.000018
    private static let noiseLongitude = 0.000027

    /// A repeatable value in `-1...1` for `index`. With one `salt` for both,
    /// the longitude's noise would follow the latitude's and be a diagonal.
    private static func jitter(_ index: Int, salt: Int) -> Double {
        var hashed = UInt64(truncatingIfNeeded: index &* 2_654_435_761 &+ salt &* 2_246_822_519)
        hashed ^= hashed >> 33
        hashed = hashed &* 14_029_467_366_897_019_727
        hashed ^= hashed >> 33
        return Double(hashed % 2001) / 1000.0 - 1.0
    }

    // MARK: - The round trip

    @Test("a route survives being encoded and read back")
    func theRoundTripKeepsThePoints() throws {
        let original = Self.route(20)
        let encoded = try #require(CommunityRouteOutline.encoded(original))
        let decoded = CommunityRouteOutline.decoded(encoded)

        #expect(decoded.count == original.count)
        for (point, source) in zip(decoded, original) {
            #expect(
                point.latitude.isApproximatelyEqual(to: source.latitude, absoluteTolerance: Self.precisionTolerance)
            )
            #expect(
                point.longitude.isApproximatelyEqual(to: source.longitude, absoluteTolerance: Self.precisionTolerance)
            )
        }
    }

    /// Where a zig-zag encoding goes wrong, and where nobody testing in the
    /// Alps would notice.
    @Test("the southern and western hemispheres round-trip too")
    func signsSurviveTheRoundTrip() throws {
        let original = [
            RouteCoordinate(latitude: -33.86, longitude: -70.65),
            RouteCoordinate(latitude: -33.87, longitude: -70.66),
            RouteCoordinate(latitude: 0, longitude: 0),
            RouteCoordinate(latitude: 51.5, longitude: -0.0001),
        ]
        let encoded = try #require(CommunityRouteOutline.encoded(original))
        let decoded = CommunityRouteOutline.decoded(encoded)

        #expect(decoded.count == original.count)
        for (point, source) in zip(decoded, original) {
            #expect(
                point.latitude.isApproximatelyEqual(to: source.latitude, absoluteTolerance: Self.precisionTolerance)
            )
            #expect(
                point.longitude.isApproximatelyEqual(to: source.longitude, absoluteTolerance: Self.precisionTolerance)
            )
        }
    }

    @Test("an outline carries no elevation and no time")
    func anOutlineIsOnlyAShape() throws {
        let encoded = try #require(CommunityRouteOutline.encoded(Self.route(5)))
        let decoded = CommunityRouteOutline.decodedRoute(encoded)

        #expect(decoded.allSatisfy { $0.elevation == nil })
        #expect(decoded.allSatisfy { $0.timestamp == nil })
    }

    // MARK: - Staying small

    /// A floor as well as the budget, because a simplifier that kept only the
    /// two endpoints would meet the budget.
    @Test("a long route is thinned to the point budget")
    func aLongRouteIsThinned() {
        let outline = CommunityRouteOutline.simplified(Self.denseRoute(20_000))

        #expect(outline.count <= CommunityRouteOutline.maximumPoints)
        #expect(
            outline.count > Self.thinnedFloor,
            "a thinned route is still the shape of the walk, not its endpoints"
        )
    }

    /// Twenty-five of these arrive together.
    @Test("an outline is about a kilobyte of text")
    func anOutlineIsSmall() throws {
        let encoded = try #require(CommunityRouteOutline.encoded(Self.denseRoute(20_000)))

        #expect(encoded.utf8.count < 2048)
        #expect(
            encoded.utf8.count > Self.smallestUsefulOutlineBytes,
            "an outline that fits in a couple of hundred bytes is not a day's walk"
        )
    }

    /// Below these the outline no longer describes the walk. The fixture gives
    /// 107 points and 543 bytes.
    private static let thinnedFloor = 32
    private static let smallestUsefulOutlineBytes = 256

    @Test("thinning keeps a corner and drops a straight run")
    func thinningKeepsTheShape() {
        // Two hundred points east, then two hundred north: one corner, and
        // everything else redundant.
        let eastward = (0..<200).map { index in
            RouteCoordinate(
                latitude: Self.startLatitude,
                longitude: Self.startLongitude + Double(index) * Self.step
            )
        }
        let northward = (1..<200).map { index in
            RouteCoordinate(
                latitude: Self.startLatitude + Double(index) * Self.step,
                longitude: Self.startLongitude + 199 * Self.step
            )
        }
        let outline = CommunityRouteOutline.simplified(eastward + northward)

        #expect(outline.count == 3, "a start, the corner and an end is the whole shape")
        #expect(
            outline[1].latitude.isApproximatelyEqual(to: Self.startLatitude, absoluteTolerance: Self.precisionTolerance)
        )
        #expect(
            outline[1].longitude.isApproximatelyEqual(
                to: Self.startLongitude + 199 * Self.step,
                absoluteTolerance: Self.precisionTolerance
            )
        )
    }

    @Test("a short route is not thinned at all")
    func aShortRouteIsKeptWhole() {
        let outline = CommunityRouteOutline.simplified(Self.route(30))

        #expect(outline.count == 30)
    }

    // MARK: - Nothing to draw

    @Test("a route with no line encodes to nothing at all")
    func nothingToDrawEncodesToNil() {
        #expect(CommunityRouteOutline.encoded([]) == nil)
        #expect(CommunityRouteOutline.encoded(Self.route(1)) == nil)
    }

    // MARK: - Reading somebody else's text

    @Test("a truncated outline draws nothing")
    func aTruncatedOutlineIsRefused() throws {
        let encoded = try #require(CommunityRouteOutline.encoded(Self.route(20)))
        // Cut inside the last coordinate's digits.
        let truncated = String(encoded.dropLast())

        #expect(CommunityRouteOutline.decoded(truncated).isEmpty)
    }

    /// The one a length check would miss.
    @Test("a latitude with no longitude draws nothing")
    func anUnpairedValueIsRefused() throws {
        let single = try #require(
            CommunityRouteOutline.encoded([
                RouteCoordinate(latitude: Self.startLatitude, longitude: Self.startLongitude),
                RouteCoordinate(latitude: Self.startLatitude + Self.step, longitude: Self.startLongitude),
            ])
        )
        // The first coordinate's two values, and one more with nothing to pair
        // it with.
        let unpaired = single + single.prefix(1)

        #expect(CommunityRouteOutline.decoded(unpaired).isEmpty)
    }

    @Test("text that is not an outline draws nothing")
    func nonsenseIsRefused() {
        #expect(CommunityRouteOutline.decoded("not an outline").isEmpty)
        #expect(CommunityRouteOutline.decoded("\"\"").isEmpty)
        #expect(CommunityRouteOutline.decoded("").isEmpty)
    }

    /// `"?"` is the encoding's zero, so a pair of them is a point that has not
    /// moved, and N pairs are the shortest valid outline of exactly N points.
    @Test("an outline at the point budget is drawn")
    func anOutlineAtTheBudgetIsAccepted() {
        let atBudget = String(repeating: "??", count: CommunityRouteOutline.maximumPoints)

        #expect(CommunityRouteOutline.decoded(atBudget).count == CommunityRouteOutline.maximumPoints)
    }

    @Test("one point past the budget draws nothing")
    func anOutlineOverTheBudgetIsRefused() {
        let overBudget = String(repeating: "??", count: CommunityRouteOutline.maximumPoints + 1)

        #expect(
            CommunityRouteOutline.decoded(overBudget).isEmpty,
            "refused whole, not truncated: half a stranger's walk is a worse answer than none"
        )
    }

    @Test("an enormous outline draws nothing")
    func anEnormousOutlineIsRefused() {
        let enormous = String(repeating: "??", count: 20_000)

        #expect(CommunityRouteOutline.decoded(enormous).isEmpty)
    }

    @Test("a full-length outline this app wrote is drawn")
    func aFullLengthOutlineFromTheEncoderIsAccepted() throws {
        let encoded = try #require(
            CommunityRouteOutline.encoded(Self.route(CommunityRouteOutline.maximumPoints))
        )

        #expect(CommunityRouteOutline.decoded(encoded).count == CommunityRouteOutline.maximumPoints)
    }

    @Test("an outline that leaves the world draws nothing")
    func anImpossibleCoordinateIsRefused() throws {
        let encoded = try #require(
            CommunityRouteOutline.encoded([
                RouteCoordinate(latitude: 89.9, longitude: 12.86),
                RouteCoordinate(latitude: 89.99, longitude: 12.87),
            ])
        )
        // The format is deltas, so a second copy of the text asks for another
        // 89.9 degrees north, past the pole.
        #expect(CommunityRouteOutline.decoded(encoded + encoded).isEmpty)
    }
}
