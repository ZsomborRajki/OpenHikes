//
//  VectorTilePaperMapTests.swift
//  OpenHikesTests
//

import CoreGraphics
@testable import OpenHikes
import Testing

@Suite("OpenHikes Paper")
struct VectorTilePaperMapTests {
    private let paper = TileProvider.openHikesPaper
    private let palette = VectorTilePalette.paper

    @Test("the fifth map has its own saved choice and credits the relief it draws")
    func catalog() {
        #expect(paper.id == "osm_paper")
        #expect(TileProvider.provider(id: "osm_paper") == paper)
        #expect(TileProvider.all.firstIndex(of: paper) == 4)
        #expect(paper.name == "OpenHikes Paper")
        #expect(paper.attribution == TileProvider.openHikesTerrain.attribution)
        #expect(TileProvider.vectorProviderIDs.contains(paper.id))
        #expect(TileProvider.vectorPalette(forProviderID: paper.id) == palette)
        #expect(TileProvider.relief(forProviderID: paper.id) == .paper)
        #expect(TilePreviewSource(paper) == .tiles(providerID: paper.id))
    }

    @Test("each color is valid and has just one replacement for its role")
    func tables() throws {
        let tables = [VectorTilePaperPalette.shared] + VectorTilePaperPalette.roles.values
        for table in tables {
            var seen: Set<UInt32> = []
            for pair in table {
                let carto = try #require(VectorTilePalette.rgb(hex: pair.carto))
                #expect(VectorTilePalette.rgb(hex: pair.own) != nil)
                #expect(seen.insert(carto).inserted, "\(pair.carto) appears twice")
            }
        }
    }

    @Test("a footpath stands out in a wood and across open ground while a closed one stays faint")
    func footpathContrast() throws {
        let open = try #require(VectorTileStyle.path(.init(kind: .footway), z: 15, palette: palette))
        let blocked = VectorTileStyle.PathTraits(kind: .footway, isClosed: true)
        let closed = try #require(VectorTileStyle.path(blocked, z: 15, palette: palette))
        let path = palette.color(open.color, as: .line)
        let restricted = palette.color(closed.color, as: .line)
        for kind in ["wood", "grass", "farmland", "bare_rock", "glacier", "residential"] {
            let ground = palette.color(try #require(VectorTileStyle.landuseFills[kind]), as: .fill)
            #expect(VectorTileFixture.contrast(path, ground) >= 4.5, "\(kind)")
            #expect(VectorTileFixture.contrast(restricted, ground) < 3, "\(kind)")
        }
    }

    /// At the first zoom with footpaths, there is no pale band under a
    /// dash to help it stand out. The slope faces away from the light.
    @Test("a footpath keeps 3:1 against a wood in full shadow")
    func shadedWood() throws {
        let tile = VectorTileAddress(z: 14, x: 8800, y: 5701)
        let grid = 0...VectorTileFixture.grid
        let wood = VectorTileFixture.Layer(name: "landuse", features: [
            .init(
                type: .polygon,
                properties: ["kind": .string("wood")],
                geometry: VectorTileFixture.rectangle(x: grid, y: grid)
            ),
        ])
        let slope = ReliefFixture.heights(tile: tile) { column, row in 3000 - Float(column + row) * 30 }
        let relief = VectorTileRelief(heights: slope, shading: .paper, contours: nil)
        let layers = [VectorTileFixture.land, wood]
        let image = try VectorTileFixture.image(layers, from: tile, palette: palette, relief: relief)
        let pixels = try VectorTileFixture.rgba(of: image)
        // The trees are printed over the fill. Read the ground between them.
        let ground = pixels.withUnsafeBytes { bytes in
            (100...200).map { ReliefShading.luminance(bytes, at: (100 * image.width + $0) * 4) }.max()
        }
        let shaded = try #require(ground)
        let level = palette.color(try #require(VectorTileStyle.landuseFills["wood"]), as: .fill)
        let path = try #require(VectorTileStyle.path(.init(kind: .footway), z: tile.z, palette: palette))
        let ink = VectorTileFixture.luminance(palette.color(path.color, as: .line))
        #expect(shaded < VectorTileFixture.luminance(level))
        #expect((shaded + 0.05) / (ink + 0.05) >= 3)
    }

    @Test("only the open footway gains weight and the dashes still tell its surface", arguments: 14...19)
    func widths(z: Int) throws {
        for surface in [nil, VectorTileStyle.PathSurface.paved, .unpaved] {
            let path = VectorTileStyle.PathTraits(kind: .footway, surface: surface)
            let normal = try #require(VectorTileStyle.path(path, z: z))
            let bold = try #require(VectorTileStyle.path(path, z: z, palette: palette))
            #expect(bold.width > normal.width)
            #expect(bold.bandWidth == bold.width + 2)
            #expect(bold.dash == normal.dash)
            for gap in stride(from: 1, to: bold.dash.count, by: 2) {
                #expect(bold.dash[gap] - bold.width >= 1)
            }
        }
        for kind in VectorTileStyle.PathKind.allCases {
            let traits = VectorTileStyle.PathTraits(kind: kind, isClosed: kind == .footway)
            #expect(VectorTileStyle.path(traits, z: z, palette: palette) == VectorTileStyle.path(traits, z: z))
        }
    }

    @Test("water, woods and clearings differ in lightness and the names read against them")
    func landmarks() throws {
        let wood = palette.color(try #require(VectorTileStyle.landuseFills["forest"]), as: .fill)
        let meadow = palette.color(try #require(VectorTileStyle.landuseFills["meadow"]), as: .fill)
        let lake = palette.color(VectorTileStyle.water, as: .fill)
        let name = palette.color(VectorTileLabelStyle.look(of: .water).color, as: .text)
        let place = palette.color(VectorTileLabelStyle.look(of: .town).color, as: .text)
        let height = palette.color(VectorTileContourFigures.ink, as: .text)
        #expect(VectorTileFixture.contrast(wood, meadow) >= 1.2)
        #expect(VectorTileFixture.contrast(lake, wood) >= 1.5)
        #expect(VectorTileFixture.contrast(name, lake) >= 4.5)
        #expect(VectorTileFixture.contrast(place, wood) >= 7)
        #expect(VectorTileFixture.contrast(height, wood) >= 4.5)
    }

    @Test("Paper gives the index contours more weight and the lines between them less")
    func contourInk() throws {
        let contours = try #require(paper.relief?.contours)
        #expect(contours.plain.alpha < ReliefContours.Look.light.plain.alpha)
        #expect(contours.index.alpha > ReliefContours.Look.light.index.alpha)
    }

    /// At zoom 16 the footway's dashes cover four rows of a 2× tile.
    /// The two outer rows are only partly covered at Carto's width.
    @Test("the picture has full-width rust dashes even without heights or the extras", arguments: [false, true])
    func drawnPath(hasExtras: Bool) throws {
        let tile = VectorTileAddress(z: 16, x: 35_200, y: 22_800)
        let grid = VectorTileFixture.grid
        let line = VectorTileFixture.line([(0, grid / 2), (grid, grid / 2)])
        let way = VectorTileFixture.Feature(
            type: .line,
            properties: ["kind": .string("path"), "kind_detail": .string("footway")],
            geometry: line
        )
        let footway = VectorTileFixture.Feature(type: .line, properties: ["kind": .string("footway")], geometry: line)
        let paths = VectorTileFixture.Layer(name: "paths", features: [footway])
        let base = VectorTileFixture.Layer(name: "roads", features: [way])
        let picture = try Picture(VectorTileFixture.image(
            hasExtras ? [VectorTileFixture.land] : [VectorTileFixture.land, base],
            from: tile,
            extras: hasExtras ? [paths] : [],
            palette: paper.vectorPalette
        ))
        let middle = picture.height / 2
        let columns = 0..<picture.width
        let rustAtEdge = columns.contains { column in
            let pixel = picture[column, middle - 2]
            return pixel.red > 2 * pixel.green && pixel.green > pixel.blue
        }
        #expect(rustAtEdge)
        // The round caps come closest on the centerline. Count the pale
        // pixels between them, away from their antialiased edges.
        let gaps = columns.filter { picture[$0, middle].green > 230 }
        #expect(gaps.count >= picture.width / 5)
    }
}
