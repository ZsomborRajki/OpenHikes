//
//  VectorTileTrailIconTests.swift
//  OpenHikesTests
//
//  The icons a walker can see before Carto would show them. Use the
//  shipped point table here. The small table in VectorTilePointsTests
//  already has a bench at every zoom it tests.
//

import CoreGraphics
@testable import OpenHikes
import Synchronization
import Testing

@Suite("Trail icons on the vector map")
struct VectorTileTrailIconTests {
    private let style = VectorTilePointStyle.bundled
    private let source = VectorTileAddress(z: 15, x: 17_607, y: 11_313)

    private func draw(
        _ features: [VectorTileFixture.Feature],
        at target: VectorTileAddress,
        icons: CatalogIcons = CatalogIcons()
    ) throws -> CGImage {
        let tile = try VectorTileFixture.decoded([.init(name: "pois", features: features)])
        return try #require(VectorTileRasterizer.image(
            of: tile,
            from: source,
            drawing: target,
            language: "en",
            height: VectorTileFixture.height,
            points: VectorTilePointSet(style: style, icons: icons)
        ))
    }

    /// An unnamed bench in Stadtpark Kainzenhof, as the basemap gives it.
    /// The archive stops at zoom 15. What is visible depends on the zoom
    /// the tile is drawn at.
    @Test("a bench is drawn two zooms into the archive tile and stays off the wider map")
    func benchOnThePath() throws {
        let wider = VectorTileAddress(z: 16, x: 35_215, y: 22_627)
        let path = VectorTileAddress(z: 17, x: 70_430, y: 45_254)
        let bench = VectorTileFixture.Feature(
            type: .point,
            properties: ["kind": .string("bench"), "min_zoom": .double(17)],
            geometry: VectorTileFixture.points([(2262, 2425)])
        )
        let far = try draw([bench], at: wider)
        let near = try draw([bench], at: path)

        #expect(!VectorTileFixture.image(far, has: "#666666"))
        #expect(VectorTileFixture.image(near, has: "#666666"))
    }

    /// The bin nine grid units west of this bench would claim the space
    /// just by being farther left. Put a gate between them as well. The
    /// extras give it no min_zoom, which would leave it behind both.
    @Test("a bin yields to its bench, and both yield to a gate", arguments: [18, 19])
    func sharedSpace(z: Int) throws {
        let target = z == 18 ? VectorTileAddress(z: 18, x: 140_859, y: 90_509)
            : VectorTileAddress(z: 19, x: 281_718, y: 181_018)
        let bin = VectorTileFixture.Feature(
            type: .point,
            properties: ["kind": .string("waste_basket"), "min_zoom": .double(17)],
            geometry: VectorTileFixture.points([(1782, 2711)])
        )
        let bench = VectorTileFixture.Feature(
            type: .point,
            properties: ["kind": .string("bench"), "min_zoom": .double(17)],
            geometry: VectorTileFixture.points([(1791, 2711)])
        )
        let gate = VectorTileFixture.Feature(
            type: .point, properties: ["kind": .string("gate")], geometry: VectorTileFixture.points([(1786, 2711)])
        )
        let drawn = Mutex<[String]>([])
        let icons = CatalogIcons { asset, _, _ in
            drawn.withLock { $0.append(asset) }
            return nil
        }
        _ = try draw([bin], at: target, icons: icons)
        _ = try draw([bin, bench], at: target, icons: icons)
        _ = try draw([bin, bench, gate], at: target, icons: icons)
        let assets = drawn.withLock { $0 }
        #expect(assets == ["carto-amenity-waste_basket", "carto-amenity-bench", "carto-barrier-gate"])
    }

    @Test("only the icon comes forward, and only where the other marks have left room", arguments: [
        ("bench", nil, 17),
        ("toilets", nil, 17),
        ("information", "guidepost", 17),
        ("information", "map", 17),
        ("information", "tactile_map", 17),
        ("information", "board", 18),
        ("waste_basket", nil, 18),
    ] as [(String, String?, Int)])
    func earlierIcons(kind: String, detail: String?, start: Int) throws {
        #expect(style.look(kind: kind, detail: detail, named: true, z: start - 1) == nil)
        let early = style.look(kind: kind, detail: detail, named: true, z: start)
        let regular = style.look(kind: kind, detail: detail, named: true, z: 19)
        let look = try #require(early)
        let close = try #require(regular)
        let asset = try #require(close.icons.first?.asset)
        #expect(look.icons.first?.asset == asset)
        #expect(look.lowPriority)
        #expect(look.text == nil)
    }

    @Test("a guidepost keeps its name and height at close range and other kinds keep their zooms")
    func cartoStillApplies() throws {
        let sign = try #require(style.look(kind: "information", detail: "guidepost", named: true, z: 19))
        #expect(sign.text != nil && sign.showsElevation && !sign.lowPriority)
        #expect(style.look(kind: "information", detail: "terminal", named: true, z: 18) == nil)
        #expect(style.look(kind: "information", detail: nil, named: true, z: 18) == nil)
        #expect(style.look(kind: "toilets", detail: nil, named: false, z: 17, access: "private") == nil)
        #expect(style.look(kind: "bench", detail: nil, named: false, z: 18, access: "customers") == nil)
        let privateBench = try #require(style.look(kind: "bench", detail: nil, named: false, z: 19, access: "private"))
        #expect(try #require(privateBench.icons.first).opacity < 1)
    }
}
