//
//  TrailBasemapRenderer.swift
//  OpenHikes
//
//  Rasterizes a trail's surroundings into the App Group, because WidgetKit
//  cannot host a live map: this is the only way a widget gets a basemap. The
//  consuming side is `TrailBasemap` in OpenHikesShared.
//
//  An actor, so that overlapping calls over six slow `MKMapSnapshotter`
//  passes (three shapes, light and dark) end with the last selection on disk.
//
//  One set per trail: a pinned widget draws its trail whatever is selected.
//
//  Never on the live-fix path. The images depend only on where the trail is,
//  so they are rendered again only when its geometry changes.
//

import Foundation
import MapKit
import OpenHikesShared

#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

actor TrailBasemapRenderer {
    static let shared = TrailBasemapRenderer(
        pinnedHikeIDs: SharedHikeCatalogPublisher.pinnedTrails,
        isFiled: TrailBasemapRenderer.isFiled
    )
    private static let jpegCompressionQuality: CGFloat = 0.9

    /// Two, not the device's own scale: a 3× image decodes to 2.25× the bytes in
    /// a widget extension, which cannot recover from crossing its memory
    /// ceiling. The snapshotter returns the device's scale whatever it is asked
    /// for, so ``resampled(_:)`` applies this one.
    private static let renderScale: CGFloat = 2

    private static let renderExecutor = DispatchQueue(
        label: "com.openhikes.basemap-render",
        qos: .utility
    )

    /// What one snapshot is asked for. Internal because ``Render`` names it.
    struct RenderInput: Sendable {
        let unitRect: UnitMercatorRect
        let variant: TrailBasemapVariant
        let appearance: TrailBasemapAppearance
    }

    /// What one snapshot produced: encoded bytes, the pixel size they decode to,
    /// and the region the snapshotter covered, which need not be the one it was
    /// asked for.
    struct Rendered: Sendable {
        let data: Data
        let pixelWidth: Int
        let pixelHeight: Int
        let visibleRect: UnitMercatorRect
    }

    /// The snapshot boundary, a test seam: a suite decides what a render returns,
    /// where a live one would wait on Apple's map server.
    ///
    /// `nil` means this snapshot did not land, an ordinary outcome offline, and
    /// the pass publishes whatever else did.
    typealias Render = @Sendable (RenderInput) async -> Rendered?

    /// `nil` in a test launch that handed none in, whose passes then come to
    /// nothing, as they do offline. Readable for the suites.
    let render: Render?

    /// Which trails a placed widget is pinned to, or that WidgetKit cannot say,
    /// which decides whose set outlives a change of selection.
    /// ``PinnedTrails/unknown`` prunes nothing but the selection's own superseded
    /// frames: a set nothing draws is bytes, and a pinned one deleted on a guess
    /// is a gray widget.
    ///
    /// A seam like ``Render``, whose default is the suites': nothing is pinned.
    typealias PinnedHikes = @Sendable () async -> PinnedTrails

    private let pinnedHikeIDs: PinnedHikes

    /// Whether the App Group still has a hike's trail. A deletion can take it
    /// before the render asked for it gets here, and a map is of no use without
    /// it. A seam as well: the suites file none.
    typealias Filed = @Sendable (UUID) -> Bool

    private let isFiled: Filed

    static func isFiled(_ hikeID: UUID) -> Bool {
        SharedStore.hasTrailSnapshot(for: hikeID) || SharedStore.load()?.hikeID == hikeID
    }

    private struct RenderRequest: Equatable {
        let hikeID: UUID
        let coverage: UnitMercatorRect
    }

    /// Which bookkeeping a pass answers to.
    private enum Lane {
        /// The selected trail, which a newer selection or a deselection
        /// overtakes. Carries the ``generation`` the pass started at.
        case selection(generation: Int)
        /// A trail a widget is pinned to, which nothing but a re-render of
        /// the same trail overtakes.
        case pinned
    }

    /// The selection's render right now. A pass checks this after every
    /// suspension and abandons itself when it is no longer the one: an actor only
    /// serializes up to the next `await`.
    private var inFlight: RenderRequest?

    /// The pinned trails' renders, one per trail, which a selection change is no
    /// reason to stop.
    private var pinnedInFlight: [UUID: RenderRequest] = [:]

    /// Bumped by ``invalidate()``, so a render that began before it drops its
    /// results instead of bringing back a trail just cleared.
    private var generation = 0

    /// Injected, because `WidgetCenter` reports nothing a suite could assert on.
    private let widgetReload: TrailWidgetReload

    init(
        render: Render? = nil,
        widgetReload: TrailWidgetReload = .system,
        pinnedHikeIDs: @escaping PinnedHikes = { .known([]) },
        isFiled: @escaping Filed = { _ in true }
    ) {
        self.render = render ?? TrailBasemapRenderer.liveRender(for: AppLaunchEnvironment.launch)
        self.widgetReload = widgetReload
        self.pinnedHikeIDs = pinnedHikeIDs
        self.isFiled = isFiled
    }

    /// Whether this pass is still the one whose results are wanted.
    private func stillCurrent(_ request: RenderRequest, in lane: Lane) -> Bool {
        switch lane {
        case .selection(let startedAt):
            inFlight == request && generation == startedAt
        case .pinned:
            pinnedInFlight[request.hikeID] == request
        }
    }

    /// Every trail a pass is writing images for right now, which no prune may
    /// take: the images land before the manifest naming them does.
    private var renderingHikeIDs: Set<UUID> {
        Set(pinnedInFlight.keys).union(inFlight.map { [$0.hikeID] } ?? [])
    }

    /// Renders the selected trail's surroundings unless the images on disk
    /// already frame it. Safe to call on every selection and every foreground.
    func refreshIfNeeded(hikeID: UUID, polyline: [SharedTrailSnapshot.CodableCoordinate]) async {
        // Identical work is already running; anything else supersedes it.
        guard let request = Self.request(hikeID: hikeID, polyline: polyline),
              inFlight != request,
              isFiled(hikeID),
              !Self.isPublished(request)
        else { return }

        inFlight = request
        defer { if inFlight == request { inFlight = nil } }
        await renderAndPublish(request, in: .selection(generation: generation))
    }

    /// Renders a pinned trail's surroundings unless the images on disk already
    /// frame it. Beside the selection's render rather than through it: a launch
    /// runs both, and they would overtake each other.
    func refreshPinned(hikeID: UUID, polyline: [SharedTrailSnapshot.CodableCoordinate]) async {
        guard let request = Self.request(hikeID: hikeID, polyline: polyline),
              pinnedInFlight[hikeID] != request,
              // The selection is already rendering this set.
              inFlight != request,
              isFiled(hikeID),
              !Self.isPublished(request)
        else { return }

        pinnedInFlight[hikeID] = request
        defer { if pinnedInFlight[hikeID] == request { pinnedInFlight[hikeID] = nil } }
        await renderAndPublish(request, in: .pinned)
    }

    /// Deletes every set but those for `hikeIDs` and whatever is rendering.
    /// Through the actor, so it cannot take a pass's images between their landing
    /// and the manifest that names them.
    func prune(keeping hikeIDs: Set<UUID>) {
        SharedStore.pruneBasemaps(keeping: hikeIDs.union(renderingHikeIDs))
    }

    /// Deletes a deleted hike's set, and abandons its renders under way, which
    /// would file it again.
    func discard(_ hikeID: UUID) {
        if inFlight?.hikeID == hikeID { inFlight = nil }
        pinnedInFlight[hikeID] = nil
        SharedStore.clearBasemaps(for: hikeID)
    }

    private static func request(
        hikeID: UUID,
        polyline: [SharedTrailSnapshot.CodableCoordinate]
    ) -> RenderRequest? {
        guard polyline.count > 1, let coverage = UnitMercatorRect(bounding: polyline) else { return nil }
        return RenderRequest(hikeID: hikeID, coverage: coverage)
    }

    /// Whether the stored set already frames `request`, whole.
    private static func isPublished(_ request: RenderRequest) -> Bool {
        guard let existing = SharedStore.loadBasemapSet(for: request.hikeID) else { return false }
        return existing.coverage.isEquivalent(to: request.coverage)
            // Or a manifest whose images were pruned away would claim the work
            // is done while the widget draws the line glyph.
            && SharedStore.hasAllBasemapImages(in: existing)
            && holdsEveryCombination(existing)
            && isAtIntendedScale(existing)
    }

    /// Whether another pass could have written files under the names this one
    /// used, which come from the trail and the coverage alone: deleting ours
    /// would delete theirs.
    private func anotherPassSharesNames(with request: RenderRequest, in lane: Lane) -> Bool {
        switch lane {
        case .selection(let startedAt):
            pinnedInFlight[request.hikeID] == request
                || (inFlight == request && generation != startedAt)
        case .pinned:
            inFlight == request
        }
    }

    private func renderAndPublish(_ request: RenderRequest, in lane: Lane) async {
        let hikeID = request.hikeID
        let coverage = request.coverage

        // An early return below leaves files no manifest names. The pass removes
        // its own by name rather than pruning to a keep-set, which is safe while
        // another pass is writing.
        var written: Set<String> = []
        var published = false
        defer {
            if !published, !written.isEmpty, !anotherPassSharesNames(with: request, in: lane) {
                SharedStore.removeBasemapImages(named: written)
            }
        }

        var images: [TrailBasemap] = []
        for variant in TrailBasemapVariant.allCases {
            let framed = coverage.framed(toAspectRatio: variant.aspectRatio)
            for appearance in TrailBasemapAppearance.allCases {
                let input = RenderInput(unitRect: framed, variant: variant, appearance: appearance)
                guard let rendered = await render?(input) else { continue }
                guard stillCurrent(request, in: lane) else { return }

                let fileName = Self.fileName(
                    hikeID: hikeID,
                    coverage: coverage,
                    variant: variant,
                    appearance: appearance
                )
                // A `continue`, here and above: the snapshots are separate
                // requests, so on a flaky connection some land, and a set
                // holding the one the widget asks for draws a map.
                // ``holdsEveryCombination(_:)`` has the next refresh try again.
                guard SharedStore.writeBasemapImage(rendered.data, named: fileName) else { continue }
                written.insert(fileName)
                images.append(
                    TrailBasemap(
                        fileName: fileName,
                        variant: variant,
                        appearance: appearance,
                        pixelWidth: rendered.pixelWidth,
                        pixelHeight: rendered.pixelHeight,
                        visibleRect: rendered.visibleRect
                    )
                )
            }
        }

        // Offline. What was there stays: the widget only pairs a set with the
        // hike it was rendered for.
        guard !images.isEmpty else { return }

        // Asked before the save, so that nothing between it and the prune can
        // suspend. Only the selection leaves a set behind each time it moves.
        let pinned: PinnedTrails = switch lane {
        case .selection: await pinnedHikeIDs()
        case .pinned: .unknown
        }
        guard stillCurrent(request, in: lane) else { return }

        // The order matters: images, then the manifest that names them, then
        // the deletions, so a widget reading meanwhile sees a whole set.
        let set = TrailBasemapSet(hikeID: hikeID, coverage: coverage, images: images)
        SharedStore.saveBasemapSet(set)
        published = true
        SharedStore.pruneBasemapImages(supersededBy: set)
        if case .known(let pinned) = pinned {
            SharedStore.pruneBasemaps(keeping: pinned.union(renderingHikeIDs).union([hikeID]))
        }
        // Off the main thread already, which the App Group read behind this
        // needs.
        widgetReload.requestUnlessRecording()
    }

    /// Drops the basemaps of every trail no widget is pinned to, and has the
    /// selection's render in flight throw its results away. A pinned trail's set
    /// and render both stay.
    func invalidate() async {
        generation &+= 1
        inFlight = nil
        guard case .known(let pinned) = await pinnedHikeIDs() else { return }
        // Read after the `await`: a selection made meanwhile has images on disk
        // ahead of their manifest.
        SharedStore.pruneBasemaps(keeping: pinned.union(renderingHikeIDs))
    }

    // MARK: Naming

    /// Names images after the region they cover, so a re-render never overwrites
    /// one a widget may be reading.
    private static func fileName(
        hikeID: UUID,
        coverage: UnitMercatorRect,
        variant: TrailBasemapVariant,
        appearance: TrailBasemapAppearance
    ) -> String {
        var hasher = StableHasher()
        for value in [coverage.originX, coverage.originY, coverage.width, coverage.height] {
            hasher.combine(value)
        }
        return "\(hikeID.uuidString)-\(String(hasher.value, radix: 36))-\(variant.rawValue)-\(appearance.rawValue).jpg"
    }
}

extension TrailBasemapRenderer {
    // MARK: Rendering

    /// One corner of the region asked for, in two spellings. Past the
    /// antimeridian a corner has to be asked about inside ±180°, the only kind
    /// `point(for:)` takes, and measured at the longitude the region names it by,
    /// or the east corner lands west of the west one.
    private struct Corner {
        let latitude: Double
        /// As the region names it — may run past ±180°.
        let longitude: Double
        /// The same place, inside ±180°.
        let coordinate: CLLocationCoordinate2D

        init(latitude: Double, unitX: Double) {
            self.latitude = latitude
            longitude = Mercator.longitude(unitX: unitX)
            coordinate = CLLocationCoordinate2D(
                latitude: latitude,
                longitude: Mercator.longitude(unitX: Mercator.wrappedUnitX(unitX))
            )
        }
    }

    /// MapKit's, or `nil` for a test launch, UI tests included: a snapshot is
    /// fetched from Apple's servers, and its files land in the App Group after
    /// the test that published the trail has ended.
    static func liveRender(for launch: AppLaunchEnvironment.Configuration) -> Render? {
        guard !launch.isRunningTests else { return nil }
        return renderWithMapKit
    }

    private static func renderWithMapKit(_ input: RenderInput) async -> Rendered? {
        let options = MKMapSnapshotter.Options()
        let world = MKMapSize.world.width
        options.mapRect = MKMapRect(
            x: input.unitRect.originX * world,
            y: input.unitRect.originY * world,
            width: input.unitRect.width * world,
            height: input.unitRect.height * world
        )
        options.size = input.variant.pointSize

        // `.muted` stays legible under somebody else's line, and at 320 points
        // wide pins would compete with it.
        let configuration = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
        configuration.pointOfInterestFilter = .excludingAll
        options.preferredConfiguration = configuration

        #if canImport(UIKit)
        options.traitCollection = await snapshotTraits(for: input.appearance)
        #elseif canImport(AppKit)
        // No scale here: AppKit renders at the screen's backing scale.
        options.appearance = NSAppearance(named: input.appearance == .dark ? .darkAqua : .aqua)
        #endif

        let northWest = Corner(
            latitude: Mercator.latitude(unitY: input.unitRect.originY),
            unitX: input.unitRect.originX
        )
        let southEast = Corner(
            latitude: Mercator.latitude(unitY: input.unitRect.originY + input.unitRect.height),
            unitX: input.unitRect.originX + input.unitRect.width
        )

        let snapshotter = MKMapSnapshotter(options: options)
        return await withTaskExecutorPreference(renderExecutor) {
            guard let snapshot = try? await snapshotter.start() else { return nil }
            return measure(
                snapshot,
                northWest: northWest,
                southEast: southEast
            )
        }
    }

    /// On the main actor because UIKit's mutable traits are isolated to it. The
    /// snapshotter ignores `displayScale`: see ``renderScale``.
    #if canImport(UIKit)
    @MainActor
    private static func snapshotTraits(
        for appearance: TrailBasemapAppearance
    ) -> UITraitCollection {
        UITraitCollection { traits in
            traits.userInterfaceStyle = appearance == .dark ? .dark : .light
            traits.displayScale = renderScale
        }
    }
    #endif

    /// Works out what the snapshot covers, because the snapshotter may adjust the
    /// region it was given, and a few points of drift put the trail beside its
    /// valley. From `point(for:)` rather than `MKMapPoint`, so the result is in
    /// ``Mercator``'s terms, which the widget projects with.
    private static func measure(
        _ snapshot: MKMapSnapshotter.Snapshot,
        northWest: Corner,
        southEast: Corner
    ) -> Rendered? {
        let pointNW = snapshot.point(for: northWest.coordinate)
        let pointSE = snapshot.point(for: southEast.coordinate)
        let imageSize = snapshot.image.size

        guard let visibleRect = UnitMercatorRect(
            imageWidth: Double(imageSize.width),
            imageHeight: Double(imageSize.height),
            .init(
                latitude: northWest.latitude,
                longitude: northWest.longitude,
                x: Double(pointNW.x),
                y: Double(pointNW.y)
            ),
            .init(
                latitude: southEast.latitude,
                longitude: southEast.longitude,
                x: Double(pointSE.x),
                y: Double(pointSE.y)
            )
        ) else { return nil }

        guard let encoded = encode(snapshot.image) else { return nil }
        return Rendered(
            data: encoded.data,
            pixelWidth: encoded.pixelWidth,
            pixelHeight: encoded.pixelHeight,
            visibleRect: visibleRect
        )
    }

    /// Internal so the suite can hand ``encode(_:)`` an image at a chosen scale
    /// and read back what reaches disk.
    struct Encoded {
        let data: Data
        let pixelWidth: Int
        let pixelHeight: Int
    }

    /// JPEG at ``renderScale``: a map the widget decodes within a hard memory
    /// budget. The trail line is drawn on top, never baked in.
    static func encode(_ image: PlatformImage) -> Encoded? {
        let scaled = resampled(image)
        #if canImport(UIKit)
        guard let data = scaled.jpegData(compressionQuality: jpegCompressionQuality) else { return nil }
        return Encoded(
            data: data,
            pixelWidth: Int((scaled.size.width * scaled.scale).rounded()),
            pixelHeight: Int((scaled.size.height * scaled.scale).rounded())
        )
        #elseif canImport(AppKit)
        guard let tiff = image.tiffRepresentation,
              let representation = NSBitmapImageRep(data: tiff),
              let data = representation.representation(
                  using: .jpeg,
                  properties: [.compressionFactor: jpegCompressionQuality]
              )
        else { return nil }
        return Encoded(data: data, pixelWidth: representation.pixelsWide, pixelHeight: representation.pixelsHigh)
        #else
        return nil
        #endif
    }

    /// Redraws `image` at ``renderScale``. The only way: every scale knob the
    /// snapshotter has is ignored, `options.scale` included. About 2 ms an image
    /// here, for a decode 2.25× smaller in the extension.
    private static func resampled(_ image: PlatformImage) -> PlatformImage {
        #if canImport(UIKit)
        guard image.scale > renderScale else { return image }
        let format = UIGraphicsImageRendererFormat()
        format.scale = renderScale
        // Nothing to see through, so no alpha channel in the resample or the
        // JPEG.
        format.opaque = true
        return UIGraphicsImageRenderer(size: image.size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: image.size))
        }
        #else
        // AppKit renders at the screen's backing scale. Unbuilt.
        return image
        #endif
    }

    /// The pixel size an image of `variant` is meant to reach disk at.
    static func intendedPixelSize(for variant: TrailBasemapVariant) -> (width: Int, height: Int) {
        (
            width: Int((variant.pointSize.width * renderScale).rounded()),
            height: Int((variant.pointSize.height * renderScale).rounded())
        )
    }

    /// Whether every shape and appearance the widget can ask for is in this
    /// manifest. The other checks ask only about the images a manifest names, so
    /// without this a set one short would be accepted until the trail's geometry
    /// changed.
    static func holdsEveryCombination(_ set: TrailBasemapSet) -> Bool {
        for variant in TrailBasemapVariant.allCases {
            for appearance in TrailBasemapAppearance.allCases
            where !set.images.contains(
                where: { $0.variant == variant && $0.appearance == appearance }
            ) {
                return false
            }
        }
        return true
    }

    /// Whether every image `set` names is at ``renderScale``. It cannot loop:
    /// ``encode(_:)`` reports the size of a context it built at that scale.
    static func isAtIntendedScale(_ set: TrailBasemapSet) -> Bool {
        set.images.allSatisfy { image in
            let intended = intendedPixelSize(for: image.variant)
            return image.pixelWidth == intended.width && image.pixelHeight == intended.height
        }
    }
}

/// Internal only because ``TrailBasemapRenderer/encode(_:)`` is.
#if canImport(UIKit)
typealias PlatformImage = UIImage
#elseif canImport(AppKit)
typealias PlatformImage = NSImage
#endif
