//
//  TrailBasemapTests+WholeLine.swift
//  OpenHikesSharedTests
//
//  Whether the map a view is about to fill draws the whole trail. A view
//  near the shape its map was rendered at loses only the padding. One far
//  from it, which is what a set without that shape leaves, loses the trail's
//  ends, and has to be told so it can draw the line alone.
//

import CoreGraphics
import Foundation
@testable import OpenHikesShared
import Testing

// swiftlint:disable no_magic_numbers

extension TrailBasemapTests {
    /// The Trail Stats widget's map panel.
    private static let panel = CGSize(width: 101, height: 158)

    /// A map of `variant` framed round the trail as the renderer frames it.
    private static func basemap(
        _ variant: TrailBasemapVariant,
        _ appearance: TrailBasemapAppearance = .light
    ) -> TrailBasemap {
        let size = variant.pointSize
        return TrailBasemap(
            fileName: "\(variant.rawValue)-\(appearance.rawValue).jpg",
            variant: variant,
            appearance: appearance,
            pixelWidth: Int(size.width) * 2,
            pixelHeight: Int(size.height) * 2,
            visibleRect: coverage.framed(toAspectRatio: variant.aspectRatio)
        )
    }

    private static func set(_ images: [TrailBasemap]) -> TrailBasemapSet {
        TrailBasemapSet(hikeID: UUID(), coverage: coverage, images: images)
    }

    @Test("a map rendered at the view's own shape shows the whole trail")
    func ownShapeShowsTheTrail() {
        #expect(Self.basemap(.tall).shows(Self.trail, filling: Self.panel))
        #expect(Self.basemap(.square).shows(Self.trail, filling: CGSize(width: 158, height: 158)))
        #expect(Self.basemap(.wide).shows(Self.trail, filling: CGSize(width: 338, height: 158)))
    }

    /// The trail is about as wide as it is tall, so an upright view filled
    /// with its square map crops both its sides, and with its wide map more.
    @Test("a map of another shape that crops the trail does not show it")
    func otherShapeCropsTheTrail() {
        #expect(!Self.basemap(.square).shows(Self.trail, filling: Self.panel))
        #expect(!Self.basemap(.wide).shows(Self.trail, filling: Self.panel))
    }

    /// The crop is of the map, not of the trail: a trail running up the
    /// middle of a square map is all there in an upright view of it.
    @Test("a map of another shape still serves a trail the crop leaves whole")
    func otherShapeCanStillShowATrail() {
        let middle = Self.coverage.midX
        let upright = Self.trail.map { point in
            SharedTrailSnapshot.CodableCoordinate(
                latitude: point.latitude,
                longitude: Mercator.longitude(unitX: middle)
            )
        }
        #expect(Self.basemap(.square).shows(upright, filling: Self.panel))
    }

    /// A set from before the upright shape existed, and one a render left
    /// short of it.
    @Test("a set without the view's shape offers no map where the others would crop the trail")
    func setWithoutTheShapeOffersNothing() {
        let older = Self.set([Self.basemap(.square), Self.basemap(.square, .dark), Self.basemap(.wide)])
        #expect(older.image(showingAll: Self.trail, in: Self.panel, appearance: .light) == nil)
        #expect(older.image(showingAll: Self.trail, in: Self.panel, appearance: .dark) == nil)
        // The plain question still answers, for a view that takes the crop.
        #expect(older.image(forAspectRatio: Self.panel.width / Self.panel.height, appearance: .light) != nil)
    }

    @Test("a set with the view's shape offers it, in the other appearance if it must")
    func setWithTheShapeOffersIt() {
        let whole = Self.set(TrailBasemapVariant.allCases.map { Self.basemap($0) })
        #expect(whole.image(showingAll: Self.trail, in: Self.panel, appearance: .light)?.variant == .tall)
        #expect(whole.image(showingAll: Self.trail, in: Self.panel, appearance: .dark)?.variant == .tall)
    }

    @Test("a view with no size is offered no map")
    func noSizeNoMap() {
        let whole = Self.set(TrailBasemapVariant.allCases.map { Self.basemap($0) })
        #expect(whole.image(showingAll: Self.trail, in: .zero, appearance: .light) == nil)
    }
}

// swiftlint:enable no_magic_numbers
