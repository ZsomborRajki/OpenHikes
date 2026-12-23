//
//  PhotoTileMetrics.swift
//  OpenHikes
//
//  How big a photograph is drawn when it is one of several. The strips share
//  one size because they show the same photographs: a hiker moving from the
//  hike's strip to the share form's would otherwise see them change size. The
//  discovery grid's cell is larger, because choosing photographs is all that
//  sheet does.
//

import CoreGraphics

/// The figures the photo strips and the discovery grid share.
enum PhotoTileMetrics {
    /// One thumbnail in a horizontal strip. Three and a half to the width of a
    /// phone, so a strip shows that it scrolls.
    static let stripTileSize: CGFloat = 96
    /// One cell in the discovery sheet's grid.
    static let gridCellSize: CGFloat = 104
    static let spacing: CGFloat = 8
    static let cornerRadius: CGFloat = 12
}
