//
//  HikeLinkAlerts.swift
//  OpenHikes
//
//  The alerts *Share Link* and *Stop Sharing Link* put up — see
//  ``HikeLinkRequest`` for what each says and when.
//
//  What *Share Link* ends on, the share sheet or a failure, is UIKit's,
//  through ``HikeLinkPresenter``, which argues why. The question *Stop
//  Sharing Link?* is SwiftUI's: it comes up at a tap. A stop that fails says
//  so through the presenter, once the question has gone.
//
//  Attached to the hike's action row, inside the map sheet's contents (*Present
//  modals from inside the sheet's contents* in `AGENTS.md`), and never to the
//  *Share* menu itself, where an alert is not presented at all.
//

import SwiftUI

extension View {
    /// Presents `request`'s alerts, stopping the hike's links through
    /// `stop` once the hiker says so.
    func hikeLinkAlerts(_ request: HikeLinkRequest, stop: @escaping () -> Void) -> some View {
        modifier(HikeLinkAlerts(request: request, stop: stop))
    }
}

/// A modifier so that its own body, and nothing above it, reads the request
/// — see *Render isolation* in `AGENTS.md`.
private struct HikeLinkAlerts: ViewModifier {
    @Bindable var request: HikeLinkRequest
    let stop: () -> Void

    #if canImport(UIKit)
    @State private var presenter = HikeLinkPresenter()
    #endif

    func body(content: Content) -> some View {
        content
            .alert("Stop Sharing Link?", isPresented: $request.isConfirmingStop) {
                Button("Stop Sharing", role: .destructive, action: stop)
                Button("Cancel", role: .cancel) { /* dismiss */ }
            } message: {
                Text("The link stops working for everyone who has it.")
            }
            #if canImport(UIKit)
            .onChange(of: request.stage) {
                presenter.show(request)
            }
            #endif
    }
}
