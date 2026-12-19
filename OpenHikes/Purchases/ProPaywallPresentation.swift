//
//  ProPaywallPresentation.swift
//  OpenHikes
//
//  Whether the paywall is up over the map.
//
//  The paywall had two ways in, a locked card on *Map Modes* and Settings'
//  row, and each presents it from the screen it is on. Drawing a route with
//  a finger is the first thing behind OpenHikes Pro whose control is on the
//  map itself (``TrailDraftTracing``), so its paywall is one of the things a
//  map control opens: raised on the map, and presented from inside the map
//  sheet's contents or from a place card over them, whichever is in front —
//  see ``MapControlModals`` for why it cannot be attached anywhere else.
//

import SwiftUI

/// Whether the paywall is up over the map.
///
/// A reference type the root view holds through ``MapControlModals``, as
/// ``MapModesPresentation`` is and for its reason.
@Observable
final class ProPaywallPresentation {
    /// Non-isolated so releasing the last reference never requires proving
    /// we're on the main actor — see ``LocationManager``'s deinit for why.
    nonisolated deinit { /* intentionally empty */ }

    private(set) var isPresented = false

    /// The flag, for ``MapControlModals/binding(_:for:)`` to drive the sheet
    /// from. Building it reads the flag, so the modifier that builds it in
    /// its body is the flag's reader.
    var isPresentedBinding: Binding<Bool> {
        Binding(get: { self.isPresented }, set: { self.isPresented = $0 })
    }

    /// Raised by a control on the map that the subscription is behind.
    func present() {
        isPresented = true
    }

    func dismiss() {
        isPresented = false
    }
}
