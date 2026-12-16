//
//  PhotoTileClip.swift
//  OpenHikes
//
//  A photograph cut to its tile, for a finger as well as for the eye.
//
//  A tile draws its picture `.scaledToFill()`: laid out at the picture's own
//  shape, as wide or as tall as covering the tile takes, and centred on it.
//  A clip cuts only what is drawn. SwiftUI still hit-tests the picture, and
//  frames its accessibility element, at the size it was laid out at. So a
//  panorama in a strip of squares reached across the tiles either side of
//  it, and took the taps of those drawn before it, which a stack draws
//  beneath it. On a curated route's strip, with a panorama from Wikimedia
//  Commons, the tile beside it opened the panorama and the first opened
//  nothing at all. An ordinary 4:3 photograph reaches 16 points past its
//  square too, across the gap and onto its neighbour's edge.
//
//  So the touches are cut to the shape the picture is, and a tile answers for
//  its own square and nothing past it. Every photograph filled into a frame
//  is clipped through here, in a strip or not: a tall one in a card reaches
//  over what stands above it just as far.
//

import SwiftUI

extension View {
    /// Cuts this tile's picture, and the touches it takes, to a rounded
    /// rectangle — see this file's header.
    func photoTileClip(cornerRadius: CGFloat) -> some View {
        clipShape(.rect(cornerRadius: cornerRadius))
            .contentShape(.rect(cornerRadius: cornerRadius))
    }
}
