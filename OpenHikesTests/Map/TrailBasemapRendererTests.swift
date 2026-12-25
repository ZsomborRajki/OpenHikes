//
//  TrailBasemapRendererTests.swift
//  OpenHikesTests
//
//  The widget draws whatever the manifest points at and cannot repair it, so
//  what is pinned is the store: a manifest always has its images, and no image
//  outlives the manifest that names it.
//
//  No test reaches `MKMapSnapshotter`: each injects the render's result, and a
//  renderer handed none has none. A pass suspends at every snapshot and
//  another call can enter there, so a burst is asserted through that
//  invariant, never through which caller won.
//

import CoreGraphics
import Foundation
@testable import OpenHikes
import OpenHikesData
import OpenHikesShared
import Synchronization
import Testing
import UIKit

// periphery:ignore:parameters renderer - `renderer` is the `isolated`
// parameter that puts this function on the renderer's executor, which is the
// measurement. A plain `periphery:ignore` is reported as superfluous.
/// Runs on `renderer`'s own executor, so it measures the isolation and does
/// not restate the declaration.
private func runsOnMainThread(on renderer: isolated TrailBasemapRenderer) -> Bool {
    pthread_main_np() != 0
}

/// With the snapshot boundary injected the suite needs nothing near a minute.
@Suite(
    "Trail basemap rendering",
    .serialized,
    .timeLimit(.minutes(1)),
    .enabled(if: SharedStoreProbe.isAvailable)
)
final class TrailBasemapRendererTests {
    /// Written out, because `pointSize × renderScale` would restate the
    /// implementation.
    nonisolated static let expectedSquarePixels = (width: 640, height: 640)
    nonisolated static let expectedWidePixels = (width: 760, height: 360)
    nonisolated static let expectedTallPixels = (width: 240, height: 376)

    nonisolated static func expectedPixels(for variant: TrailBasemapVariant) -> (width: Int, height: Int) {
        switch variant {
        case .square: expectedSquarePixels
        case .tall: expectedTallPixels
        case .wide: expectedWidePixels
        }
    }

    struct Image: Hashable {
        let variant: TrailBasemapVariant
        let appearance: TrailBasemapAppearance

        nonisolated init(_ variant: TrailBasemapVariant, _ appearance: TrailBasemapAppearance) {
            self.variant = variant
            self.appearance = appearance
        }
    }

    /// Every combination a manifest has to carry. From the enumerations, so
    /// that a new case widens what is asserted.
    nonisolated static let everyImage: [Image] = TrailBasemapVariant.allCases.flatMap { variant in
        TrailBasemapAppearance.allCases.map { Image(variant, $0) }
    }

    /// A ~1 km trail with bends in both axes, in the Chiemgau Alps.
    nonisolated static let trail: [SharedTrailSnapshot.CodableCoordinate] = [
        .init(latitude: 47.6501, longitude: 12.8602),
        .init(latitude: 47.6518, longitude: 12.8631),
        .init(latitude: 47.6529, longitude: 12.8677),
        .init(latitude: 47.6544, longitude: 12.8702),
    ]

    /// Not an image: the renderer never reads these bytes back.
    nonisolated static let imageBytes = Data("not-a-jpeg".utf8)

    /// What a snapshot would have produced. The bytes name the image they
    /// stand for, and the pixel size is the renderer's own, because
    /// `refreshIfNeeded` takes any other for stale. What is asserted about the
    /// size is ``expectedSquarePixels`` and its neighbors.
    nonisolated static func rendered(
        for input: TrailBasemapRenderer.RenderInput
    ) -> TrailBasemapRenderer.Rendered {
        let pixels = TrailBasemapRenderer.intendedPixelSize(for: input.variant)
        return TrailBasemapRenderer.Rendered(
            data: renderedBytes(for: input.variant, input.appearance),
            pixelWidth: pixels.width,
            pixelHeight: pixels.height,
            visibleRect: input.unitRect
        )
    }

    /// The bytes ``rendered(for:)`` writes for one image.
    nonisolated static func renderedBytes(
        for variant: TrailBasemapVariant,
        _ appearance: TrailBasemapAppearance
    ) -> Data {
        Data("\(variant.rawValue)-\(appearance.rawValue)".utf8)
    }

    /// A renderer whose snapshots all fail, as they do offline.
    nonisolated static func failingRenderer() -> TrailBasemapRenderer {
        TrailBasemapRenderer { _ in nil }
    }

    /// A renderer that must never be asked, for the tests that a guard runs
    /// before the render loop. ``failingRenderer()`` would let a broken guard
    /// pass: a refused render leaves the store untouched too, which is what
    /// those tests assert.
    nonisolated static func unusedRenderer(
        sourceLocation: SourceLocation = #_sourceLocation
    ) -> TrailBasemapRenderer {
        TrailBasemapRenderer { input in
            Issue.record(
                "a render reached the snapshot boundary: \(input.variant.rawValue)/\(input.appearance.rawValue)",
                sourceLocation: sourceLocation
            )
            return nil
        }
    }

    nonisolated static let identicalPoints = Array(repeating: trail[0], count: 5)
    nonisolated static let meridian: [SharedTrailSnapshot.CodableCoordinate] = [
        .init(latitude: 47.6001, longitude: 12.8602),
        .init(latitude: 47.7001, longitude: 12.8602),
    ]
    nonisolated static let parallel: [SharedTrailSnapshot.CodableCoordinate] = [
        .init(latitude: 47.6501, longitude: 12.8002),
        .init(latitude: 47.6501, longitude: 12.9002),
    ]
    nonisolated static let poleToPole: [SharedTrailSnapshot.CodableCoordinate] = [
        .init(latitude: -90, longitude: 0),
        .init(latitude: 90, longitude: 0),
    ]
    nonisolated static let antimeridian: [SharedTrailSnapshot.CodableCoordinate] = [
        .init(latitude: 47.6501, longitude: 179.99),
        .init(latitude: 47.6601, longitude: -179.99),
    ]
    nonisolated static let notANumber: [SharedTrailSnapshot.CodableCoordinate] = [
        .init(latitude: .nan, longitude: .nan),
        .init(latitude: 47.6501, longitude: 12.8602),
    ]

    /// Shapes a receiver, an importer or a decimator can leave a route in.
    nonisolated static let degenerateShapes: [(name: String, polyline: [SharedTrailSnapshot.CodableCoordinate])] = [
        ("all points identical", identicalPoints),
        ("a pure meridian", meridian),
        ("a pure parallel", parallel),
        ("pole to pole", poleToPole),
        ("across the antimeridian", antimeridian),
        ("a coordinate that is not a number", notANumber),
    ]

    init() {
        SharedStore.clearBasemaps()
    }

    /// Not `SharedStore.clear()`: the widget's trail snapshot belongs to the
    /// feed suites, and `invalidateLeavesTheWidgetSnapshotAlone` could not
    /// tell the two apart.
    deinit {
        SharedStore.clearBasemaps()
    }

    // MARK: Store fixtures

    /// `SharedStore` keeps the directory's name private, so this is a copy.
    /// `seededImagesLandWhereTheSuiteLooks` holds it: under a wrong name every
    /// orphan check below would pass on an empty set.
    ///
    /// Internal for `TrailBasemapRendererTests+Overlap.swift`.
    enum Container {
        static let directoryName = "basemaps"

        static var url: URL? {
            FileManager.default
                .containerURL(forSecurityApplicationGroupIdentifier: SharedStore.appGroupID)?
                .appendingPathComponent(directoryName, isDirectory: true)
        }

        static var fileNames: Set<String> {
            guard let url, let contents = try? FileManager.default.contentsOfDirectory(
                at: url,
                includingPropertiesForKeys: nil
            ) else { return [] }
            return Set(contents.map(\.lastPathComponent))
        }
    }

    private static func basemap(named fileName: String, _ image: Image) -> TrailBasemap {
        let pixels = TrailBasemapRenderer.intendedPixelSize(for: image.variant)
        return TrailBasemap(
            fileName: fileName,
            variant: image.variant,
            appearance: image.appearance,
            pixelWidth: pixels.width,
            pixelHeight: pixels.height,
            visibleRect: UnitMercatorRect(bounding: trail) ?? UnitMercatorRect(
                originX: 0,
                originY: 0,
                width: 1,
                height: 1
            )
        )
    }

    /// Publishes a manifest for `hikeID` covering `coverage`, with every image
    /// it names on disk. Every combination by default, because the renderer's
    /// short-circuit trusts no manifest that is short of one.
    @discardableResult private static func seedPublishedSet(
        hikeID: UUID,
        coverage: UnitMercatorRect,
        holding combinations: [Image] = everyImage
    ) -> TrailBasemapSet {
        let images = combinations.map { image in
            basemap(
                named: "\(hikeID.uuidString)-seed-\(image.variant.rawValue)-\(image.appearance.rawValue).jpg",
                image
            )
        }
        for image in images {
            SharedStore.writeBasemapImage(imageBytes, named: image.fileName)
        }
        let set = TrailBasemapSet(hikeID: hikeID, coverage: coverage, images: images)
        SharedStore.saveBasemapSet(set)
        return set
    }

    /// The store never names an image it does not have, which leaves the
    /// widget on the line glyph, and never keeps one nothing names, which
    /// nothing else sweeps.
    static func expectConsistentStore(
        for hikeIDs: [UUID],
        _ comment: Comment,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        let manifests = hikeIDs.compactMap { SharedStore.loadBasemapSet(for: $0) }
        for manifest in manifests {
            #expect(
                SharedStore.hasAllBasemapImages(in: manifest),
                "\(comment): a published manifest is missing its images",
                sourceLocation: sourceLocation
            )
        }
        let advertised = Set(manifests.flatMap { $0.images.map(\.fileName) })
        let orphans = Container.fileNames.subtracting(advertised)
        #expect(
            orphans.isEmpty,
            "\(comment): basemap images nothing points at: \(orphans.sorted())",
            sourceLocation: sourceLocation
        )
    }
}

// MARK: - The suite's own footing

extension TrailBasemapRendererTests {
    @Test("a seeded image lands where this suite looks for it")
    func seededImagesLandWhereTheSuiteLooks() throws {
        let name = "footing-probe-square-light.jpg"
        #expect(SharedStore.writeBasemapImage(Self.imageBytes, named: name))

        #expect(Self.Container.fileNames.contains(name))
        #expect(SharedStore.basemapImageData(named: name) == Self.imageBytes)

        let url = try #require(Self.Container.url).appendingPathComponent(name)
        #expect(FileManager.default.fileExists(atPath: url.path))
    }
}

// MARK: - Invalidation

extension TrailBasemapRendererTests {
    /// The manifest alone would not do: images left behind would be seen by no
    /// reader and reclaimed by nothing until some later prune.
    @Test("invalidating drops the manifest and the image bytes together")
    func invalidateRemovesTheManifestAndTheImages() async throws {
        let hikeID = UUID()
        let coverage = try #require(UnitMercatorRect(bounding: Self.trail))
        let seeded = Self.seedPublishedSet(hikeID: hikeID, coverage: coverage)
        let fileName = try #require(seeded.images.first?.fileName)

        try #require(SharedStore.loadBasemapSet(for: hikeID) != nil)
        try #require(SharedStore.basemapImageData(named: fileName) != nil)

        await TrailBasemapRenderer().invalidate()

        #expect(SharedStore.loadBasemapSet(for: hikeID) == nil)
        #expect(SharedStore.basemapImageData(named: fileName) == nil)
        #expect(Self.Container.fileNames.isEmpty)
    }

    @Test("invalidating leaves the widget's trail snapshot alone")
    func invalidateLeavesTheWidgetSnapshotAlone() async throws {
        let hikeID = UUID()
        SharedStore.save(
            SharedTrailSnapshot(
                hikeID: hikeID,
                title: "Ridge",
                tintHex: "#FF8800",
                totalDistanceMeters: 1000,
                polyline: Self.trail
            )
        )
        Self.seedPublishedSet(
            hikeID: hikeID,
            coverage: try #require(UnitMercatorRect(bounding: Self.trail))
        )
        try #require(SharedStore.load() != nil)

        await TrailBasemapRenderer().invalidate()

        #expect(SharedStore.loadBasemapSet(for: hikeID) == nil)
        #expect(SharedStore.load()?.hikeID == hikeID, "the widget still has a trail to draw")

        SharedStore.clear()
    }

    @Test("invalidating an empty store is a no-op, not a failure")
    func invalidateOnAnEmptyStoreIsHarmless() async {
        let renderer = TrailBasemapRenderer()
        await renderer.invalidate()
        await renderer.invalidate()

        #expect(Self.Container.fileNames.isEmpty)
        #expect(SharedStore.loadBasemapSet(for: UUID()) == nil)
    }
}

// MARK: - What is refused before any network is touched

extension TrailBasemapRendererTests {
    /// `shared` too, because every suite that publishes a trail reaches it.
    /// Looked at, and never asked to draw: a live snapshot fails no `#expect`.
    @Test("this launch has no live render, in the app's renderer or in one of a suite's own")
    func thisLaunchHasNoLiveRender() async {
        #expect(await TrailBasemapRenderer.shared.render == nil)
        #expect(await TrailBasemapRenderer().render == nil)
    }

    @Test("an ordinary launch renders with MapKit, and no launch under test does")
    func onlyAnOrdinaryLaunchHasALiveRender() {
        let ordinary = AppLaunchEnvironment.Configuration(arguments: ["OpenHikes"])
        let uiTest = AppLaunchEnvironment.Configuration(arguments: ["OpenHikes", "--ui-testing"])
        let hosted = AppLaunchEnvironment.Configuration(arguments: ["OpenHikes"], isHostingTests: true)

        #expect(TrailBasemapRenderer.liveRender(for: ordinary) != nil)
        #expect(TrailBasemapRenderer.liveRender(for: uiTest) == nil)
        #expect(TrailBasemapRenderer.liveRender(for: hosted) == nil)
    }

    /// The set is the trail's own and out of date, so the pass runs. It has to
    /// leave the old map, and not a set that would count as the new one.
    @Test("without a render, a trail's outdated map is left exactly as it is")
    func withoutARenderTheStoreIsLeftAlone() async throws {
        let renderer = TrailBasemapRenderer()
        try #require(await renderer.render == nil, "or this test would ask Apple's servers")
        let hikeID = UUID()
        let seeded = Self.seedPublishedSet(
            hikeID: hikeID,
            coverage: try #require(UnitMercatorRect(bounding: Self.meridian))
        )

        await renderer.refreshIfNeeded(hikeID: hikeID, polyline: Self.trail)

        #expect(SharedStore.loadBasemapSet(for: hikeID) == seeded)
        #expect(Self.Container.fileNames == Set(seeded.images.map(\.fileName)))
    }

    /// The guard runs before the store is read, so a manifest for the same
    /// hike survives.
    @Test("a polyline of fewer than two points renders nothing", arguments: [0, 1])
    func tooFewPointsRenderNothing(pointCount: Int) async throws {
        let hikeID = UUID()
        let coverage = try #require(UnitMercatorRect(bounding: Self.trail))
        let seeded = Self.seedPublishedSet(hikeID: hikeID, coverage: coverage)

        await Self.unusedRenderer().refreshIfNeeded(
            hikeID: hikeID,
            polyline: Array(Self.trail.prefix(pointCount))
        )

        #expect(SharedStore.loadBasemapSet(for: hikeID) == seeded)
        #expect(Self.Container.fileNames == Set(seeded.images.map(\.fileName)))
    }

    /// The common case: every foreground and every selection change asks, and
    /// rendering the same pixels again still costs six snapshots and a widget
    /// reload.
    @Test("a trail the stored manifest already frames is left exactly as it is")
    func coveredTrailIsLeftExactlyAsItIs() async throws {
        let hikeID = UUID()
        let coverage = try #require(UnitMercatorRect(bounding: Self.trail))
        let seeded = Self.seedPublishedSet(hikeID: hikeID, coverage: coverage)

        await Self.unusedRenderer().refreshIfNeeded(hikeID: hikeID, polyline: Self.trail)

        #expect(SharedStore.loadBasemapSet(for: hikeID) == seeded)
        #expect(Self.Container.fileNames == Set(seeded.images.map(\.fileName)))
        #expect(SharedStore.basemapImageData(named: seeded.images[0].fileName) == Self.imageBytes)
    }

    @Test("a manifest missing a combination is rendered again rather than trusted")
    func partialManifestIsRenderedAgain() async throws {
        let hikeID = UUID()
        let coverage = try #require(UnitMercatorRect(bounding: Self.trail))
        Self.seedPublishedSet(
            hikeID: hikeID,
            coverage: coverage,
            holding: Self.everyImage.filter { $0.appearance == .light }
        )
        let renderer = TrailBasemapRenderer { Self.rendered(for: $0) }

        await renderer.refreshIfNeeded(hikeID: hikeID, polyline: Self.trail)

        let published = try #require(SharedStore.loadBasemapSet(for: hikeID))
        #expect(
            Set(published.images.map { Self.Image($0.variant, $0.appearance) })
                == Set(Self.everyImage)
        )
        Self.expectConsistentStore(for: [hikeID], "after re-rendering a partial manifest")
    }

    @Test("a manifest is never served to a hike it wasn't rendered for")
    func aManifestIsNeverServedToAnotherHike() throws {
        let rendered = UUID()
        let seeded = Self.seedPublishedSet(
            hikeID: rendered,
            coverage: try #require(UnitMercatorRect(bounding: Self.trail))
        )

        #expect(SharedStore.loadBasemapSet(for: rendered) == seeded)
        #expect(SharedStore.loadBasemapSet(for: UUID()) == nil)
    }
}

// MARK: - Deterministic render outcomes

extension TrailBasemapRendererTests {
    /// The pixel expectations are ``expectedPixels(for:)`` and not
    /// `intendedPixelSize(for:)`, which the stub was built from.
    @Test("a successful render publishes every variant with controlled metadata")
    func successfulRenderPublishesControlledMetadata() async throws {
        let hikeID = UUID()
        let coverage = try #require(UnitMercatorRect(bounding: Self.trail))
        let renderer = TrailBasemapRenderer { input in Self.rendered(for: input) }

        await renderer.refreshIfNeeded(hikeID: hikeID, polyline: Self.trail)

        let published = try #require(SharedStore.loadBasemapSet(for: hikeID))
        #expect(published.coverage == coverage)
        #expect(published.images.count == Self.everyImage.count)
        #expect(Set(published.images.map { Self.Image($0.variant, $0.appearance) }) == Set(Self.everyImage))
        for image in published.images {
            let expectedPixels = Self.expectedPixels(for: image.variant)
            let label = "\(image.variant.rawValue)/\(image.appearance.rawValue)"
            #expect(
                image.visibleRect == coverage.framed(toAspectRatio: image.variant.aspectRatio),
                "\(label) recorded a region the render did not report"
            )
            #expect(image.pixelWidth == expectedPixels.width, "\(label) recorded the wrong width")
            #expect(image.pixelHeight == expectedPixels.height, "\(label) recorded the wrong height")
            #expect(
                SharedStore.basemapImageData(named: image.fileName)
                    == Self.renderedBytes(for: image.variant, image.appearance),
                "\(label) points at another image's bytes"
            )
        }
        Self.expectConsistentStore(for: [hikeID], "after a successful render")
    }

    /// The injected sink is the only way to tell: `WidgetCenter` reports no
    /// reload, so a pass that called it directly would publish the same
    /// manifest. That the gate refuses during a recording is asserted in
    /// `WidgetFeedBudgetTests`.
    @Test("a published render asks for the redraw through the recording gate")
    func publishedRenderAsksThroughTheGate() async {
        let reloads = WidgetReloadSpy()
        let renderer = TrailBasemapRenderer(
            render: { input in Self.rendered(for: input) },
            widgetReload: reloads.reload
        )

        await renderer.refreshIfNeeded(hikeID: UUID(), polyline: Self.trail)

        #expect(reloads.count == 1, "a pass that published has to ask for the widget to be redrawn")
    }

    @Test("forced snapshot failures return without replacing the previous set")
    func failedRenderLeavesThePreviousSetIntact() async throws {
        let previousHike = UUID()
        let seeded = Self.seedPublishedSet(
            hikeID: previousHike,
            coverage: try #require(UnitMercatorRect(bounding: Self.trail))
        )
        let subject = UUID()

        await Self.failingRenderer().refreshIfNeeded(hikeID: subject, polyline: Self.trail)

        #expect(SharedStore.loadBasemapSet(for: previousHike) == seeded)
        #expect(SharedStore.loadBasemapSet(for: subject) == nil)
        #expect(Self.Container.fileNames == Set(seeded.images.map(\.fileName)))
    }

    /// The set may be short, because the widget draws a map from the one image
    /// it asks for. But every entry it names has its bytes, and the trail it
    /// replaced took its own images with it.
    @Test("a partly failed render publishes the images that did land")
    func partialSuccessPublishesTheImagesThatLanded() async throws {
        let previousHike = UUID()
        Self.seedPublishedSet(
            hikeID: previousHike,
            coverage: try #require(UnitMercatorRect(bounding: Self.trail))
        )
        let subject = UUID()
        let renderer = TrailBasemapRenderer { input in
            input.appearance == .light ? Self.rendered(for: input) : nil
        }

        await renderer.refreshIfNeeded(hikeID: subject, polyline: Self.trail)

        let published = try #require(SharedStore.loadBasemapSet(for: subject))
        #expect(
            Set(published.images.map { Self.Image($0.variant, $0.appearance) })
                == Set(Self.everyImage.filter { $0.appearance == .light })
        )
        #expect(SharedStore.loadBasemapSet(for: previousHike) == nil)
        Self.expectConsistentStore(for: [previousHike, subject], "after partial success")
    }
}

// MARK: - Geometry that has no business being a map

extension TrailBasemapRendererTests {
    /// The NaN case stops at the first guard today. It stays in the table
    /// because the store has to survive a refusal anywhere in the pass.
    @Test("degenerate geometry leaves a store the widget can read", arguments: degenerateShapes)
    func degenerateGeometryLeavesAConsistentStore(
        shape: (name: String, polyline: [SharedTrailSnapshot.CodableCoordinate])
    ) async {
        let hikeID = UUID()
        await Self.failingRenderer().refreshIfNeeded(hikeID: hikeID, polyline: shape.polyline)

        Self.expectConsistentStore(for: [hikeID], Comment(rawValue: shape.name))
    }

    /// The same shapes against a store that holds another trail's set, the
    /// only case in which the prune has work to do.
    @Test(
        "degenerate geometry hands over from another trail cleanly",
        arguments: degenerateShapes
    )
    func degenerateGeometryHandsOverCleanly(
        shape: (name: String, polyline: [SharedTrailSnapshot.CodableCoordinate])
    ) async throws {
        let neighbor = UUID()
        let seeded = Self.seedPublishedSet(
            hikeID: neighbor,
            coverage: try #require(UnitMercatorRect(bounding: Self.trail))
        )
        let subject = UUID()

        await Self.failingRenderer().refreshIfNeeded(hikeID: subject, polyline: shape.polyline)

        Self.expectConsistentStore(for: [neighbor, subject], Comment(rawValue: shape.name))

        let neighborImage = SharedStore.basemapImageData(named: seeded.images[0].fileName)
        if SharedStore.loadBasemapSet(for: neighbor) == nil {
            #expect(
                neighborImage == nil,
                "\(shape.name) replaced the manifest but left the superseded image on disk"
            )
        } else {
            #expect(
                neighborImage == Self.imageBytes,
                "\(shape.name) kept the manifest but deleted the image it points at"
            )
        }
    }

    /// Asserted on the region: framed wrong, the snapshot asked for is of
    /// nearly the whole world.
    @Test("a trail across the antimeridian is framed at walking scale")
    func antimeridianCoverageStaysTight() throws {
        let coverage = try #require(UnitMercatorRect(bounding: Self.antimeridian))
        let metersPerUnit = Mercator.metersPerUnit(atLatitude: coverage.centerLatitude)
        // The trail is about 1.5 km of longitude.
        #expect(coverage.width * metersPerUnit < 10_000, "the box came out \(coverage.width) of the world wide")

        for variant in TrailBasemapVariant.allCases {
            let framed = coverage.framed(toAspectRatio: variant.aspectRatio)
            #expect(
                framed.width * metersPerUnit < 10_000,
                "\(variant.rawValue) was framed \(framed.width) of the world wide"
            )
            for point in Self.antimeridian {
                let normalized = framed.normalizedPoint(latitude: point.latitude, longitude: point.longitude)
                #expect((0...1).contains(normalized.x), "\(variant.rawValue) framed \(point.longitude)° out")
                #expect((0...1).contains(normalized.y), "\(variant.rawValue) framed \(point.latitude)° out")
            }
        }
    }
}

// MARK: - Isolation

extension TrailBasemapRendererTests {
    /// Run on the renderer's executor, because the word `actor` proves
    /// nothing: a custom `unownedExecutor` that is the main actor's compiles
    /// too.
    @Test("the renderer's own executor is not the main thread")
    func rendererDoesNotRunOnTheMainThread() async {
        #expect(pthread_main_np() != 0, "the test itself is main-actor isolated")

        let onMain = await runsOnMainThread(on: TrailBasemapRenderer())

        #expect(!onMain)
    }
}
