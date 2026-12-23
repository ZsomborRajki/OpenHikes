//
//  PhotoTileClip.swift
//  OpenHikes
//
//  A photograph cut to its tile, for a finger as well as for the eye.
//
//  A clip cuts only what is drawn. SwiftUI still hit-tests a `.scaledToFill()`
//  picture, and frames its accessibility element, at the size it was laid out
//  at, so a panorama takes the taps of the tiles before it, and a 4:3
//  photograph reaches 16 points past its square. Every photograph filled into a
//  frame is clipped through here.
//

import SwiftUI

extension View {
    /// Cuts this tile's picture, and the touches it takes, to a rounded
    /// rectangle.
    func photoTileClip(cornerRadius: CGFloat) -> some View {
        clipShape(.rect(cornerRadius: cornerRadius))
            .contentShape(.rect(cornerRadius: cornerRadius))
    }
}
