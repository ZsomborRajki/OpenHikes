//
//  MapSidePanel.swift
//  OpenHikes
//
//  The wide half of the map's primary surface: ``MapSheet`` unchanged, down
//  the leading edge with the map beside it. ``SheetLayout`` says when.
//
//  At a compact height the system ignores a sheet's detents and presents it
//  full-screen, and this sheet is kept up permanently, so an iPhone on its
//  side would have no map and no way back to one. In a wide window a sheet
//  would be a card in the middle of the bottom edge.
//
//  It is a plain overlay, so nothing about it is modal and the map keeps
//  taking touches beside it. The map is told ``MapSidePanelLayout``'s numbers,
//  so its own controls stay clear. Where the window has height to spare the
//  panel is only as tall as its screen needs: ``SidePanelFit``.
//

import SwiftUI

/// The panel's fixed geometry. A type of its own because ``MapSidePanel`` is
/// generic, so it can hold no stored static and the map could not name it.
enum MapSidePanelLayout {
    /// Wide enough for a hike row's title, distance and badge, and narrow enough
    /// to leave the map the larger half on every iPhone. Fixed, because the map is
    /// told the same number and a fraction would have the root view's body read the
    /// window's width.
    static let width: CGFloat = 320

    /// The gap between the panel and the edges of the screen.
    static let margin: CGFloat = 12

    static let cornerRadius: CGFloat = 24

    /// The least a panel fitted to its screen stands: room for the search field
    /// and a row or two under it.
    static let minimumHeight: CGFloat = width

    /// The room a fitted panel leaves under a plain list's last row, which would
    /// otherwise end in the panel's rounded corners.
    static let listClearance: CGFloat = margin

    /// How far the map's own controls are pushed off the leading edge to clear the
    /// panel: see ``MapView/sidePanelInset``.
    static var mapInset: CGFloat { width + margin * 2 }
}

struct MapSidePanel<Content: View>: View {
    /// How tall the panel stands where the window has height to spare. Read here
    /// and by nothing above, so a screen that grows a row re-runs only this body.
    var fit: SidePanelFit
    @ViewBuilder var content: Content

    var body: some View {
        content
            // Only here, so the same screens in a sheet report to nobody.
            .environment(\.sidePanelFit, fit)
            .frame(width: MapSidePanelLayout.width)
            // A ceiling and not a height, so a screen longer than the window is
            // given the window and scrolls.
            .frame(maxHeight: fit.height ?? .infinity)
            // An overlay has no system sheet material of its own.
            .background {
                #if os(visionOS)
                Color.clear
                #else
                Color.clear.glassSurface(
                    .regular,
                    in: .rect(cornerRadius: MapSidePanelLayout.cornerRadius)
                )
                #endif
            }
            .clipShape(.rect(cornerRadius: MapSidePanelLayout.cornerRadius))
            .padding(MapSidePanelLayout.margin)
            .accessibilityIdentifier("map-side-panel")
    }
}
