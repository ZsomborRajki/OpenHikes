//
//  TrailMapView.swift
//  OpenHikesShared
//
//  The iOS widget's trail visual: a real basemap, pre-rendered by the app
//  (see `TrailBasemapRenderer`), with the trail line and last-known position
//  drawn on top in exact registration.
//
//  Everything is drawn in one `Canvas` on purpose. The image has to be
//  aspect-filled into a widget whose shape doesn't quite match any rendered
//  variant, and the line has to land on the same pixels the image put that
//  piece of ground on — so image placement and coordinate projection share a
//  single rect computed once, instead of a `.scaledToFill()` image and an
//  overlay each doing their own arithmetic and drifting apart at the edges.
//
//  Falls straight back to ``TrailGlyphView`` whenever there's no usable
//  image: before the first render finishes, if a render failed (they need
//  network), or if the files were pruned. The widget always draws something.
//

import SwiftUI

#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

public struct TrailMapView: View {
    private let polyline: [SharedTrailSnapshot.CodableCoordinate]
    /// ``SharedTrailSnapshot/pauseIndices``, or a recording's own, into
    /// `polyline`: the legs drawn as a pause rather than as trail. Empty for
    /// a line with no pauses.
    private let pauseIndices: [Int]
    private let liveFix: SharedTrailSnapshot.CodableCoordinate?
    private let basemaps: TrailBasemapSet?
    private let tint: Color
    private let lineWidth: CGFloat
    private let ends: TrailEndMarks
    private let wayBehind: TrailWayBehind?
    private let imageData: (String) -> Data?

    @Environment(\.colorScheme) private var colorScheme

    /// - Parameters:
    ///   - ends: which of the line's ends are marked. Neither, unless asked.
    ///   - wayBehind: where the hiker has got to, to draw the way behind
    ///     them apart from the way ahead — see ``TrailWayBehind``. `nil`
    ///     draws the whole line alike.
    ///   - imageData: where the rendered bytes come from. Defaults to
    ///     the App Group, which is the only place they live in the shipping
    ///     app — injectable so this view can also be rendered in a preview or a
    ///     test, neither of which has an App Group container to read from.
    public init(
        polyline: [SharedTrailSnapshot.CodableCoordinate],
        basemaps: TrailBasemapSet?,
        tint: Color,
        pauseIndices: [Int] = [],
        liveFix: SharedTrailSnapshot.CodableCoordinate? = nil,
        lineWidth: CGFloat = 3,
        ends: TrailEndMarks = .neither,
        wayBehind: TrailWayBehind? = nil,
        imageData: @escaping (String) -> Data? = SharedStore.basemapImageData(named:)
    ) {
        self.polyline = polyline
        self.pauseIndices = pauseIndices
        self.liveFix = liveFix
        self.basemaps = basemaps
        self.tint = tint
        self.lineWidth = lineWidth
        self.ends = ends
        self.wayBehind = wayBehind
        self.imageData = imageData
    }

    private var marks: TrailStroke.Marks {
        TrailStroke.Marks(ends: ends, wayBehind: wayBehind)
    }

    public var body: some View {
        GeometryReader { proxy in
            if let resolved = resolvedBasemap(for: proxy.size) {
                Canvas { context, size in
                    // The fill rect overflows the view on one axis by design;
                    // without this the overflow would paint outside the
                    // widget's rounded content area.
                    context.clip(to: Path(CGRect(origin: .zero, size: size)))

                    let imageRect = Self.aspectFillRect(aspectRatio: resolved.basemap.aspectRatio, in: size)
                    context.draw(resolved.image.interpolation(.high), in: imageRect)

                    func place(_ coordinate: SharedTrailSnapshot.CodableCoordinate) -> CGPoint {
                        resolved.basemap.point(of: coordinate, in: imageRect)
                    }

                    TrailStroke.draw(
                        TrailStroke.Pieces(points: polyline.map(place), pauseIndices: pauseIndices),
                        liveFixPoint: liveFix.map(place),
                        style: TrailStroke.Style(
                            tint: tint,
                            lineWidth: lineWidth,
                            casing: TrailStroke.Casing(map: resolved.basemap.appearance)
                        ),
                        marks: marks,
                        in: &context
                    )
                }
            } else {
                // A rendered basemap frames the trail with padding of its
                // own, which is what keeps the line clear of anything drawn
                // over this view. The fit-to-bounds glyph has no such margin
                // and would otherwise run to the edges — and under the text —
                // now that this fills its whole container.
                TrailGlyphView(
                    polyline: polyline,
                    tint: tint,
                    pauseIndices: pauseIndices,
                    liveFix: liveFix,
                    lineWidth: lineWidth,
                    marks: marks
                )
                    .padding(Self.plainLineMargin(lineWidth: lineWidth))
            }
        }
    }

    private struct ResolvedBasemap {
        let basemap: TrailBasemap
        let image: Image
    }

    /// Picks the image for this size and appearance and loads it. Reading and
    /// decoding synchronously in the render pass is deliberate: a widget's
    /// view tree is rendered to a static snapshot, so there's no later pass
    /// in which an asynchronously-loaded image could appear.
    private func resolvedBasemap(for size: CGSize) -> ResolvedBasemap? {
        guard let basemap = basemap(for: size, appearance: TrailBasemapAppearance(colorScheme)),
              let data = imageData(basemap.fileName),
              let image = Image(basemapData: data)
        else { return nil }
        return ResolvedBasemap(basemap: basemap, image: image)
    }

    /// The map this view draws at `size`, before its image is read.
    private func basemap(for size: CGSize, appearance: TrailBasemapAppearance) -> TrailBasemap? {
        guard size.width > 0, size.height > 0, polyline.count > 1 else { return nil }
        return basemaps?.image(forAspectRatio: size.width / size.height, appearance: appearance)
    }

    /// The rect an image of `aspectRatio` occupies when scaled to cover
    /// `size` and centered — i.e. `.scaledToFill()`, computed rather than
    /// applied so the projection above can use the same numbers.
    nonisolated static func aspectFillRect(
        aspectRatio: Double,
        in size: CGSize
    ) -> CGRect {
        guard aspectRatio.isFinite, aspectRatio > 0, size.height > 0 else { return CGRect(origin: .zero, size: size) }
        let viewAspect = size.width / size.height
        let filled = aspectRatio > viewAspect
            ? CGSize(width: size.height * aspectRatio, height: size.height)
            : CGSize(width: size.width, height: size.width / aspectRatio)
        return CGRect(
            x: (size.width - filled.width) / 2,
            y: (size.height - filled.height) / 2,
            width: filled.width,
            height: filled.height
        )
    }
}

public extension TrailMapView {
    /// How far inside the room it is given the view holds a line with no
    /// map under it, before the room it fits the line's own marks in: what
    /// keeps the line off whatever is drawn over the view's edges. Whoever
    /// takes more off the view to clear something counts this as cleared
    /// already.
    static func plainLineMargin(lineWidth: CGFloat) -> CGFloat {
        lineWidth * plainLineMarginWidths
    }

    private static var plainLineMarginWidths: CGFloat { 4 }

    /// The room under the line this view draws over its map when it is
    /// given `size`, or `nil` where it has no map for that and fits the
    /// line to the view instead.
    ///
    /// The same map, the same fill and the same projection as ``body``, so
    /// what is measured is what is drawn. Asked of the view and not of its
    /// parts, so that it cannot be asked about another line. It reads no
    /// image: a map whose file is gone is measured as if it were drawn.
    ///
    /// - Parameter appearance: the map the view draws: its color scheme's.
    func lineRoom(in size: CGSize, appearance: TrailBasemapAppearance) -> TrailLineRoom? {
        guard let basemap = basemap(for: size, appearance: appearance) else { return nil }
        let imageRect = Self.aspectFillRect(aspectRatio: basemap.aspectRatio, in: size)
        return TrailStroke.room(
            under: TrailStroke.Pieces(
                points: polyline.map { basemap.point(of: $0, in: imageRect) },
                pauseIndices: pauseIndices
            ),
            liveFixPoint: liveFix.map { basemap.point(of: $0, in: imageRect) },
            reach: TrailStroke.Reach(
                lineWidth: lineWidth,
                casing: TrailStroke.Casing(map: basemap.appearance),
                ends: ends
            ),
            in: size
        )
    }
}

public extension TrailBasemap {
    /// Where `coordinate` is drawn when this image is placed in `imageRect`:
    /// the one projection the map's line and the questions about it share.
    internal func point(of coordinate: SharedTrailSnapshot.CodableCoordinate, in imageRect: CGRect) -> CGPoint {
        let normalized = visibleRect.normalizedPoint(
            latitude: coordinate.latitude,
            longitude: coordinate.longitude
        )
        return CGPoint(
            x: imageRect.minX + normalized.x * imageRect.width,
            y: imageRect.minY + normalized.y * imageRect.height
        )
    }

    /// Whether a view of `size` that this image fills draws every point of
    /// `polyline`, with none of them cropped away.
    func shows(_ polyline: [SharedTrailSnapshot.CodableCoordinate], filling size: CGSize) -> Bool {
        let imageRect = TrailMapView.aspectFillRect(aspectRatio: aspectRatio, in: size)
        // A point the fill puts on the view's very edge is still drawn.
        let view = CGRect(origin: .zero, size: size).insetBy(dx: -Self.edgeSlack, dy: -Self.edgeSlack)
        return polyline.allSatisfy { view.contains(point(of: $0, in: imageRect)) }
    }

    private static let edgeSlack: CGFloat = 0.5
}

public extension TrailBasemapSet {
    /// The image a view of `size` draws under `polyline`, or `nil` where the
    /// best there is would crop the line.
    ///
    /// ``image(forAspectRatio:appearance:)`` falls back across shape, so that
    /// a half-rendered set still draws a map, and a shape near the view's
    /// own loses only the padding it was rendered with. A set rendered
    /// before a shape existed, or one a render left short of it, holds only
    /// shapes far from the view's, and filling the view with one of those
    /// crops the trail itself. A view that would sooner draw the whole line
    /// with no map under it asks here.
    func image(
        showingAll polyline: [SharedTrailSnapshot.CodableCoordinate],
        in size: CGSize,
        appearance: TrailBasemapAppearance
    ) -> TrailBasemap? {
        guard size.width > 0, size.height > 0,
              let basemap = image(forAspectRatio: size.width / size.height, appearance: appearance),
              basemap.shows(polyline, filling: size) else { return nil }
        return basemap
    }
}

extension Image {
    /// Decodes a basemap image. Returns `nil` rather than a placeholder so
    /// the caller falls back to the line-only glyph — a broken-image box in a
    /// widget is worse than no map.
    init?(basemapData data: Data) {
        #if canImport(UIKit)
        guard let image = UIImage(data: data) else { return nil }
        self.init(uiImage: image)
        #elseif canImport(AppKit)
        guard let image = NSImage(data: data) else { return nil }
        self.init(nsImage: image)
        #else
        return nil
        #endif
    }
}

public extension TrailBasemapAppearance {
    /// The images a view drawn in `colorScheme` is given.
    init(_ colorScheme: ColorScheme) {
        self = colorScheme == .dark ? .dark : .light
    }
}
