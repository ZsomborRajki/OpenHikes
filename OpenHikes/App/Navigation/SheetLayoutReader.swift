//
//  SheetLayoutReader.swift
//  OpenHikes
//
//  The vertical size class and the window's size are read here and nowhere
//  else, to decide whether the sheet's contents belong in ``MapSidePanel``.
//
//  `OpenHikesView` must not read either: an `@Environment` read re-runs its
//  body, and the map update that follows, at every scene transition. What
//  leaves here is ``SheetPresentation/layout``, which changes only when the
//  window changes shape.
//

import SwiftUI

extension SheetLayout {
    /// The narrowest window, at a regular height, that the panel is used in:
    /// one that leaves the map at least as wide as the panel beside it.
    static let minimumPanelWindowWidth = MapSidePanelLayout.mapInset * 2

    /// The shape the map screen takes in a window of `size`, the space it is
    /// laid out in inside the safe area.
    ///
    /// **A compact height always gets the panel**, because there the system
    /// ignores the sheet's detents and presents it over the whole map. See
    /// ``SheetLayout``.
    ///
    /// **A window wide enough gets it by choice.** There the sheet is a card
    /// in the middle of the bottom edge, with map on both sides of it. The
    /// rule is the width and never the device: a narrowed iPad window keeps
    /// the sheet, and an iPad keeps the panel through a rotation.
    init(windowSize size: CGSize, isCompactHeight: Bool) {
        let hasRoomForPanel = size.width >= Self.minimumPanelWindowWidth
        self = isCompactHeight || hasRoomForPanel ? .sidePanel : .bottomSheet
    }
}

struct SheetLayoutReader: View {
    var presentation: SheetPresentation
    /// Withdrawn along with the sheet: in a side panel nothing reports a top
    /// edge, and its last reading would still land on the map.
    var metrics: SheetMetrics

    #if os(macOS)
    /// macOS has no compact height. A wide window still takes the panel.
    private var isCompactHeight: Bool { false }
    #else
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    private var isCompactHeight: Bool { verticalSizeClass == .compact }
    #endif

    var body: some View {
        // The size of the root view's own space, which a background is laid
        // out in. A geometry reader, so the first answer is already the
        // window's own.
        //
        // Not shortened by the keyboard, so that a rule that reads the height
        // cannot turn the sheet into the panel because someone started typing.
        GeometryReader { proxy in
            Color.clear
                .accessibilityHidden(true)
                // `initial`, because the first report is what puts the sheet
                // up at all: see ``SheetPresentation/isSheetPresented``.
                .onChange(
                    of: SheetLayout(windowSize: proxy.size, isCompactHeight: isCompactHeight),
                    initial: true
                ) { _, layout in
                    presentation.layout = layout
                    if layout == .sidePanel { metrics.withdraw() }
                }
                // Whether a panel has height to spare for standing only as
                // tall as its screen: see ``SidePanelFit/fitsContent``. On its
                // own, because a panel can change height class and stay a
                // panel, as an iPhone Duo on its side does.
                .onChange(of: isCompactHeight, initial: true) { _, isCompact in
                    presentation.panelFit.fitsContent = !isCompact
                }
        }
        .ignoresSafeArea(.keyboard)
    }
}
