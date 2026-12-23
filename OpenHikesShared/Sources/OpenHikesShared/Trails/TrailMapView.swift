//
//  TrailMapView.swift
//  OpenHikesShared
//
//  The iOS widget's trail visual: a basemap the app rendered, with the trail
//  line and last-known position on top. ``TrailGlyphView`` where there is no
//  usable image.
//
//  One `Canvas` draws both, because the image is aspect-filled and the line
//  has to land on the same pixels: placement and projection share one rect.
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
    /// `polyline`.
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
    ///   - wayBehind: `nil` draws the whole line alike.
    ///   - imageData: where the rendered bytes come from, replaced by a preview
    ///     or a test, neither of which has an App Group to read.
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
                    // The fill rect overflows the view on one axis by design.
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
                // A basemap frames the trail with padding of its own, and the
                // glyph does not: without this the line would run under the
                // text.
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

    /// Reads and decodes in the render pass on purpose: a widget is rendered
    /// once to a static snapshot, so an image loaded later would never appear.
    private func resolvedBasemap(for size: CGSize) -> ResolvedBasemap? {
        guard let basemap = basemap(for: size, appearance: TrailBasemapAppearance(colorScheme)),
              let data = imageData(basemap.fileName),
              let image = Image(basemapData: data)
        else { return nil }
        return ResolvedBasemap(basemap: basemap, image: image)
    }

    private func basemap(for size: CGSize, appearance: TrailBasemapAppearance) -> TrailBasemap? {
        guard size.width > 0, size.height > 0, polyline.count > 1 else { return nil }
        return basemaps?.image(forAspectRatio: size.width / size.height, appearance: appearance)
    }

    /// The rect an image of `aspectRatio` occupies when scaled to cover `size`
    /// and centered.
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
    /// How far inside its room the view holds a line with no map under it.
    /// Whoever takes more off the view to clear something counts this as
    /// cleared already.
    static func plainLineMargin(lineWidth: CGFloat) -> CGFloat {
        lineWidth * plainLineMarginWidths
    }

    private static var plainLineMarginWidths: CGFloat { 4 }

    /// The room under the line this view draws over its map, or `nil` where it
    /// has no map for `size`. The same map, fill and projection as ``body``, so
    /// what is measured is what is drawn; a map whose file is gone is measured
    /// as if drawn.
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
    /// Where `coordinate` is drawn when this image is placed in `imageRect`.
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
    /// `polyline`.
    func shows(_ polyline: [SharedTrailSnapshot.CodableCoordinate], filling size: CGSize) -> Bool {
        let imageRect = TrailMapView.aspectFillRect(aspectRatio: aspectRatio, in: size)
        let view = CGRect(origin: .zero, size: size).insetBy(dx: -Self.edgeSlack, dy: -Self.edgeSlack)
        return polyline.allSatisfy { view.contains(point(of: $0, in: imageRect)) }
    }

    private static let edgeSlack: CGFloat = 0.5
}

public extension TrailBasemapSet {
    /// The image a view of `size` draws under `polyline`, or `nil` where the
    /// best there is would crop the line: a set rendered before a shape existed
    /// holds only shapes far from the view's.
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
    /// `nil` rather than a placeholder, so the caller falls back to the glyph.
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
    init(_ colorScheme: ColorScheme) {
        self = colorScheme == .dark ? .dark : .light
    }
}
