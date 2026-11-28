//
//  StorageBreakdownTests.swift
//  OpenHikesTests
//
//  The storage page draws what the app keeps as one bar of four segments,
//  and a country download is a thousand times a map cache. So the bar has two
//  things to get right at once: every part that holds anything can be seen,
//  and the segments still fill the bar and no more.
//

@testable import OpenHikes
import RealModule
import Testing

@Suite("What the app keeps on the device, as a bar")
struct StorageBreakdownTests {
    private typealias Part = StorageBreakdown.Part

    private static let megabyte: Int64 = 1024 * 1024

    /// A country beside everything else, as a device that has one looks.
    private static let withACountry = StorageBreakdown(
        offlineMaps: 4210 * megabyte,
        hikeMaps: 312 * megabyte,
        photos: 941 * megabyte,
        mapCache: 3 * megabyte
    )

    private static func shares(of breakdown: StorageBreakdown) -> [Double] {
        Part.allCases.map { breakdown.share(of: $0) }
    }

    @Test("the total is the four amounts added up")
    func total() {
        #expect(Self.withACountry.total == (4210 + 312 + 941 + 3) * Self.megabyte)
    }

    @Test("the segments fill the bar exactly")
    func sharesAddUpToTheBar() {
        let whole = Self.shares(of: Self.withACountry).reduce(0, +)
        #expect(whole.isApproximatelyEqual(to: 1, absoluteTolerance: 1e-9))
    }

    @Test("a few megabytes beside a country are still a segment that can be seen")
    func smallPartIsRaised() {
        let breakdown = Self.withACountry
        let toScale = Double(breakdown.mapCache) / Double(breakdown.total)
        #expect(toScale < 0.001, "drawn to scale the cache would be a sliver")
        // Raised to the smallest share, then scaled with the rest: a little
        // under it, and many times what it would be to scale.
        #expect(breakdown.share(of: .mapCache) > StorageBreakdown.smallestShare * 0.9)
        #expect(breakdown.share(of: .mapCache) <= StorageBreakdown.smallestShare)
    }

    @Test("raising a small part keeps the order of the amounts")
    func orderIsKept() {
        let breakdown = Self.withACountry
        #expect(breakdown.share(of: .offlineMaps) > breakdown.share(of: .photos))
        #expect(breakdown.share(of: .photos) > breakdown.share(of: .hikeMaps))
        #expect(breakdown.share(of: .hikeMaps) > breakdown.share(of: .mapCache))
    }

    @Test("a part with nothing in it takes none of the bar")
    func emptyPartTakesNothing() {
        let breakdown = StorageBreakdown(offlineMaps: 0, hikeMaps: 40 * Self.megabyte, photos: 0, mapCache: 0)
        #expect(breakdown.share(of: .offlineMaps) == 0)
        #expect(breakdown.share(of: .photos) == 0)
        #expect(breakdown.share(of: .mapCache) == 0)
        #expect(breakdown.share(of: .hikeMaps).isApproximatelyEqual(to: 1, absoluteTolerance: 1e-9))
    }

    @Test("with nothing stored the bar is its empty track")
    func nothingStored() {
        let breakdown = StorageBreakdown(offlineMaps: 0, hikeMaps: 0, photos: 0, mapCache: 0)
        #expect(breakdown.total == 0)
        #expect(Self.shares(of: breakdown) == [0, 0, 0, 0])
    }

    @Test("amounts that are alike are drawn to scale")
    func alikeAmountsAreToScale() {
        let breakdown = StorageBreakdown(
            offlineMaps: 100 * Self.megabyte,
            hikeMaps: 100 * Self.megabyte,
            photos: 100 * Self.megabyte,
            mapCache: 100 * Self.megabyte
        )
        for share in Self.shares(of: breakdown) {
            #expect(share.isApproximatelyEqual(to: 0.25, absoluteTolerance: 1e-9))
        }
    }

    @Test("each part reads the amount it is named for", arguments: Part.allCases)
    func bytesOfEachPart(part: StorageBreakdown.Part) {
        let breakdown = StorageBreakdown(offlineMaps: 1, hikeMaps: 2, photos: 3, mapCache: 4)
        let expected: Int64 = switch part {
        case .offlineMaps: 1
        case .hikeMaps: 2
        case .photos: 3
        case .mapCache: 4
        }
        #expect(breakdown.bytes(of: part) == expected)
    }
}
