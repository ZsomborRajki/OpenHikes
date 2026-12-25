//
//  HikeLinkAlerts.swift
//  OpenHikes
//
//  The question *Stop Sharing Link?*, and ``HikeLinkPresenter`` for what a
//  request ends on.
//
//  Attached to the hike's action row, inside the map sheet's contents, and
//  never to the *Share* menu itself, where an alert is not presented at all.
//

import SwiftUI

extension View {
    func hikeLinkAlerts(_ request: HikeLinkRequest, stop: @escaping () -> Void) -> some View {
        modifier(HikeLinkAlerts(request: request, stop: stop))
    }
}

/// A modifier so that its own body, and nothing above it, reads the request.
private struct HikeLinkAlerts: ViewModifier {
    @Bindable var request: HikeLinkRequest
    let stop: () -> Void

    func body(content: Content) -> some View {
        content
            .alert("Stop Sharing Link?", isPresented: $request.isConfirmingStop) {
                Button("Stop Sharing", role: .destructive, action: stop)
                Button("Cancel", role: .cancel) { /* dismiss */ }
            } message: {
                Text("The link stops working for everyone who has it.")
            }
            #if canImport(UIKit)
            .onDisappear { request.leaveScreen() }
            .onChange(of: request.stage) {
                HikeLinkPresenter.show(request)
            }
            #endif
    }
}
