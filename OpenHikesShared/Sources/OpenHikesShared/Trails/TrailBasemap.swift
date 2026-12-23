//
//  TrailBasemap.swift
//  OpenHikesShared
//
//  The map images the app renders for the widgets, which WidgetKit cannot
//  host a live map in. Each carries the patch of Earth it covers, so a widget
//  places the trail and a new fix on it without another render.
//  `TrailBasemapRenderer` in the app makes them.
//
import CoreGraphics
import Foundation

/// A rectangle in unit Web Mercator space (see ``Mercator``): the whole world
/// is `0...1` on both axes, y growing south. Not an `MKMapRect`, so that the
/// widget needs no MapKit.
public struct UnitMercatorRect: Codable, Sendable, Equatable {
    public var originX: Double
    public var originY: Double
    public var width: Double
    public var height: Double

    /// Takes the four fields as given, the only initializer that does not check
    /// ``isFinite``. For literals: a computed rect goes through the failable
    /// ones below.
    public init(originX: Double, originY: Double, width: Double, height: Double) {
        self.originX = originX
        self.originY = originY
        self.width = width
        self.height = height
    }

    /// Whether every field is a number.
    ///
    /// A rect holding a `.nan` is not equal to itself, so its basemap would
    /// read as out of date forever, and `JSONEncoder` refuses to write it.
    /// Weaker than ``Mercator/isRepresentable(latitude:longitude:)`` on
    /// purpose: a longitude past the antimeridian is a real place.
    public var isFinite: Bool {
        originX.isFinite && originY.isFinite && width.isFinite && height.isFinite
    }

    /// Bounding box of `coordinates`, or `nil` if there are none or any one of
    /// them is non-finite. A single coordinate yields a zero-sized rect.
    ///
    /// x is cyclic, so the box may run past `x = 1`: a route crossing the
    /// antimeridian is bounded the short way round, where a plain min/max would
    /// answer with almost the entire world.
    ///
    /// A bad coordinate refuses the whole box: `min` and `max` can drop a
    /// `.nan` silently, leaving a finite box round a line with a hole in it.
    public init?(bounding coordinates: [SharedTrailSnapshot.CodableCoordinate]) {
        guard let first = coordinates.first, first.latitude.isFinite, first.longitude.isFinite else { return nil }
        let start = Mercator.unitPoint(latitude: first.latitude, longitude: first.longitude)
        var minY = start.y, maxY = start.y
        var unitXs: [Double] = []
        unitXs.reserveCapacity(coordinates.count)
        unitXs.append(Mercator.wrappedUnitX(start.x))
        for coordinate in coordinates.dropFirst() {
            guard coordinate.latitude.isFinite, coordinate.longitude.isFinite else { return nil }
            let point = Mercator.unitPoint(latitude: coordinate.latitude, longitude: coordinate.longitude)
            minY = min(minY, point.y); maxY = max(maxY, point.y)
            unitXs.append(Mercator.wrappedUnitX(point.x))
        }
        // This sorts, and ``TrailGlyphView`` bounds a box on every draw, so
        // give it an already decimated line.
        guard let arc = CircularSpan(enclosing: unitXs, period: 1) else { return nil }
        self.init(originX: arc.start, originY: minY, width: arc.length, height: maxY - minY)
    }

    /// A coordinate whose position within a rendered image is known.
    public struct ImageReferencePoint: Sendable, Equatable {
        public var latitude: Double
        public var longitude: Double
        /// Position in the image, in whatever coordinate space the renderer
        /// reported it.
        public var x: Double
        public var y: Double

        public var isFinite: Bool {
            latitude.isFinite && longitude.isFinite && x.isFinite && y.isFinite
        }

        public init(latitude: Double, longitude: Double, x: Double, y: Double) {
            self.latitude = latitude
            self.longitude = longitude
            self.x = x
            self.y = y
        }
    }

    /// Derives the region an image of `imageWidth` × `imageHeight` covers,
    /// given two coordinates and where they landed in it. Web Mercator is
    /// linear on both axes, so two points pin the mapping exactly.
    ///
    /// The axis directions are *measured*, because UIKit's origin is at the top
    /// left and AppKit's at the bottom left. The rect that comes out is always
    /// top-left-origin with a positive extent.
    ///
    /// Returns `nil` if the references are too close together to derive a scale
    /// from, or if an input or the result is non-finite: the scale is a ratio,
    /// so finite inputs can overflow.
    public init?(
        imageWidth: Double,
        imageHeight: Double,
        _ first: ImageReferencePoint,
        _ second: ImageReferencePoint
    ) {
        let spanX = second.x - first.x
        let spanY = second.y - first.y
        guard imageWidth.isFinite, imageHeight.isFinite, first.isFinite, second.isFinite else { return nil }
        guard abs(spanX) > 1, abs(spanY) > 1, imageWidth > 0, imageHeight > 0 else { return nil }

        let unitFirst = Mercator.unitPoint(latitude: first.latitude, longitude: first.longitude)
        let unitSecond = Mercator.unitPoint(latitude: second.latitude, longitude: second.longitude)

        // unit = base + perPoint × imagePoint, independently per axis.
        let perPointX = (unitSecond.x - unitFirst.x) / spanX
        let perPointY = (unitSecond.y - unitFirst.y) / spanY
        let baseX = unitFirst.x - first.x * perPointX
        let baseY = unitFirst.y - first.y * perPointY
        let signedWidth = imageWidth * perPointX
        let signedHeight = imageHeight * perPointY

        let candidate = Self(
            originX: signedWidth >= 0 ? baseX : baseX + signedWidth,
            originY: signedHeight >= 0 ? baseY : baseY + signedHeight,
            width: abs(signedWidth),
            height: abs(signedHeight)
        )
        guard candidate.isFinite else { return nil }
        self = candidate
    }

    public var midX: Double { originX + width / 2 }
    public var midY: Double { originY + height / 2 }

    /// The latitude to convert between meters and unit space at, since
    /// Mercator's scale varies with it.
    public var centerLatitude: Double { Mercator.latitude(unitY: midY) }

    /// Where a coordinate falls inside this rect, as a fraction of its size:
    /// `(0, 0)` is the north-west corner, `(1, 1)` the south-east one, and
    /// values outside `0...1` are off-image. x is measured from the center the
    /// short way round, so a rect that runs past `x = 1` keeps both sides of
    /// the antimeridian together.
    public func normalizedPoint(latitude: Double, longitude: Double) -> CGPoint {
        let unit = Mercator.unitPoint(latitude: latitude, longitude: longitude)
        let offsetX = Mercator.unitXOffset(from: midX, to: unit.x) + width / 2
        return CGPoint(
            x: offsetX / max(width, .leastNormalMagnitude),
            y: (unit.y - originY) / max(height, .leastNormalMagnitude)
        )
    }

    /// Expands a trail's bounding box into the region a basemap should cover.
    ///
    /// - Parameters:
    ///   - padding: room on each side, as a fraction of the trail's own size. A
    ///     widget aspect-fills the nearest rendered shape, and this is what the
    ///     fill crops: the further apart the ``TrailBasemapVariant`` shapes,
    ///     the more of it they need.
    ///   - minimumSpanMeters: floor on the area, so a short stroll keeps some
    ///     context.
    public func framed(
        toAspectRatio aspectRatio: Double,
        padding: Double = 0.15,
        minimumSpanMeters: Double = 400
    ) -> Self {
        guard aspectRatio.isFinite, aspectRatio > 0 else { return self }
        let minimumSpan = minimumSpanMeters / max(Mercator.metersPerUnit(atLatitude: centerLatitude), 1)
        let growth = 1 + 2 * padding

        var newWidth = max(width, minimumSpan) * growth
        var newHeight = max(height, minimumSpan) * growth
        // Grow the deficient axis, so the trail keeps all its padding.
        if newWidth / newHeight < aspectRatio {
            newWidth = newHeight * aspectRatio
        } else {
            newHeight = newWidth / aspectRatio
        }
        newWidth = min(newWidth, 1)
        newHeight = min(newHeight, 1)

        return Self(
            // Longitude wraps: the west edge is brought back inside the world
            // and the width runs past it, which MapKit reads as a region
            // crossing the antimeridian.
            originX: Mercator.wrappedUnitX(midX - newWidth / 2),
            // Latitude doesn't wrap, so the window is shifted. The `max` keeps
            // a NaN height from building a range that traps.
            originY: (midY - newHeight / 2).clamped(to: 0...max(0, 1 - newHeight)),
            width: newWidth,
            height: newHeight
        )
    }

    /// Whether `other` is the same rect to within `tolerance`, relative to this
    /// rect's own size.
    public func isEquivalent(to other: Self, tolerance: Double = 0.02) -> Bool {
        let slack = max(width, height) * tolerance
        guard slack > 0 else { return self == other }
        return abs(originX - other.originX) <= slack
            && abs(originY - other.originY) <= slack
            && abs(width - other.width) <= slack
            && abs(height - other.height) <= slack
    }
}

/// The shapes a basemap gets rendered in. A widget picks the closest and
/// fills it, so the mismatch crops into the padding and not into the trail.
/// ``tall`` is the Trail Stats widget's panel, which would cut a third off a
/// square: more than the padding.
public enum TrailBasemapVariant: String, Codable, Sendable, CaseIterable {
    case square = "square"
    case tall = "tall"
    case wide = "wide"

    private enum PointSize {
        static let squareSide: CGFloat = 320
        static let tallWidth: CGFloat = 120
        static let tallHeight: CGFloat = 188
        static let wideWidth: CGFloat = 380
        static let wideHeight: CGFloat = 180
    }

    /// Render size in points. Kept small: a widget extension has a hard memory
    /// ceiling, and these are decoded inside it.
    public var pointSize: CGSize {
        switch self {
        case .square: CGSize(width: PointSize.squareSide, height: PointSize.squareSide)
        case .tall: CGSize(width: PointSize.tallWidth, height: PointSize.tallHeight)
        case .wide: CGSize(width: PointSize.wideWidth, height: PointSize.wideHeight)
        }
    }

    public var aspectRatio: Double { pointSize.width / pointSize.height }

    /// The variant closest to `aspectRatio`, compared logarithmically so "twice
    /// as wide" and "half as wide" are equally far off.
    public static func best(forAspectRatio aspectRatio: Double) -> Self {
        guard aspectRatio.isFinite, aspectRatio > 0 else { return .square }
        return allCases.min { lhs, rhs in
            abs(log(lhs.aspectRatio / aspectRatio)) < abs(log(rhs.aspectRatio / aspectRatio))
        } ?? .square
    }
}

/// WidgetKit renders one timeline entry in both appearances, so both are
/// shipped.
public enum TrailBasemapAppearance: String, Codable, Sendable, CaseIterable {
    case dark = "dark"
    case light = "light"
}

public struct TrailBasemap: Codable, Sendable, Equatable {
    /// File name within the App Group's basemap directory.
    public var fileName: String
    public var variant: TrailBasemapVariant
    public var appearance: TrailBasemapAppearance
    public var pixelWidth: Int
    public var pixelHeight: Int
    /// The area the image covers, measured from the finished snapshot: the
    /// snapshotter may adjust the region it was asked for.
    public var visibleRect: UnitMercatorRect

    public init(
        fileName: String,
        variant: TrailBasemapVariant,
        appearance: TrailBasemapAppearance,
        pixelWidth: Int,
        pixelHeight: Int,
        visibleRect: UnitMercatorRect
    ) {
        self.fileName = fileName
        self.variant = variant
        self.appearance = appearance
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.visibleRect = visibleRect
    }

    public var aspectRatio: Double {
        guard pixelHeight > 0 else { return 1 }
        return Double(pixelWidth) / Double(pixelHeight)
    }
}

/// Every basemap currently on disk. Beside the trail snapshot rather than
/// inside it, because the snapshot is rewritten for a live fix and this only
/// when the trail's geometry changes.
public struct TrailBasemapSet: Codable, Sendable, Equatable {
    public var hikeID: UUID
    /// The trail's own bounding box at render time: once the current one no
    /// longer matches, the images are rendered again.
    public var coverage: UnitMercatorRect
    public var images: [TrailBasemap]
    public var generatedAt: Date

    public init(hikeID: UUID, coverage: UnitMercatorRect, images: [TrailBasemap], generatedAt: Date = .now) {
        self.hikeID = hikeID
        self.coverage = coverage
        self.images = images
        self.generatedAt = generatedAt
    }

    /// The best image for a view of `aspectRatio` in `appearance`, falling back
    /// across appearance first and then across variant.
    public func image(forAspectRatio aspectRatio: Double, appearance: TrailBasemapAppearance) -> TrailBasemap? {
        let variant = TrailBasemapVariant.best(forAspectRatio: aspectRatio)
        return images.first { $0.variant == variant && $0.appearance == appearance }
            ?? images.first { $0.variant == variant }
            ?? images.first { $0.appearance == appearance }
            ?? images.first
    }
}
