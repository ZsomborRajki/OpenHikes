//
//  MapSheetPresenter.swift
//  OpenHikes
//
//  Where the map screen's sheet is presented, and kept up. A `ViewModifier`,
//  so that a write to ``SheetPresentation/isSheetPresented`` re-runs this body
//  and not `OpenHikesView`'s. Its arguments are still evaluated in the body
//  that applies it.
//

import SwiftUI

extension View {
    /// Presents `content` as the map screen's sheet whenever
    /// ``SheetPresentation/isSheetPresented`` says so, and puts it back up if
    /// something takes it down while the window still wants a sheet.
    func presentsMapSheet(
        _ presentation: SheetPresentation,
        @ViewBuilder content: @escaping () -> some View
    ) -> some View {
        modifier(MapSheetPresenter(presentation: presentation, sheetContent: content))
    }
}

private struct MapSheetPresenter<SheetContent: View>: ViewModifier {
    let presentation: SheetPresentation
    let sheetContent: () -> SheetContent

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: Bindable(presentation).isSheetPresented) {
                sheetContent()
                    .modifier(MapSheetDetents(presentation: presentation))
                    .presentationBackgroundInteraction(.enabled(upThrough: .medium))
                    .presentationDragIndicator(.visible)
                    .interactiveDismissDisabled()
                    .horizontalSheetToolbar()
            }
            // Dismissing the GPX document picker, a UIKit controller presented
            // from a detented sheet, tears the sheet down, so it is put back
            // unless the layout says the side panel took over. The layout is
            // read in the action, so it is no input of this body.
            .onChange(of: presentation.isSheetPresented) { _, shown in
                if !shown, presentation.layout == .bottomSheet {
                    presentation.isSheetPresented = true
                }
            }
            // In a change handler, so one update *after* the one that drew the
            // new shape, and never in the same write as the layout. A card
            // open over the contents moves to the panel's copy of them only if
            // that copy is built before the sheet goes. Taken down in the same
            // update, the card goes with it, which `OrientationUITests` and
            // `MapModesUITests` check.
            .onChange(of: presentation.layout) { _, layout in
                presentation.isSheetPresented = layout == .bottomSheet
            }
    }
}

/// Building the binding reads the detent. Keep that read off the closure
/// that builds the sheet and its alerts every time it runs.
private struct MapSheetDetents: ViewModifier {
    let presentation: SheetPresentation

    func body(content: Content) -> some View {
        content.presentationDetents(SheetPresentation.detents, selection: presentation.detentBinding)
    }
}
