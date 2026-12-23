//
//  ScreenWake.swift
//  OpenHikes
//
//  Whether the display's idle timer is held off, and on whose behalf. The
//  switch is off by default, because the display is the largest single
//  consumer on the device, and nothing measurable tells a hiker reading the
//  map from an unlocked phone in a pocket.
//
//  Claims are counted, not assigned: two screens overlap across a navigation
//  transition, and a single flag would be cleared by the one that was leaving.
//

import SwiftUI
#if os(iOS)
import UIKit
#endif

/// Whether one screen's claim on the display is in force. Apart from the view,
/// so that a suite can hold the truth table.
nonisolated enum ScreenWakePolicy {
    /// - Parameters:
    ///   - enabled: the hiker's switch, ``SettingsSwitch/keepScreenAwake``.
    ///   - subjectIsLive: whether what this screen is about is happening: a
    ///     recording, or a walk under way.
    ///   - isForeground: whether anyone can see the screen.
    static func holdsDisplay(
        enabled: Bool,
        subjectIsLive: Bool,
        isForeground: Bool
    ) -> Bool {
        enabled && subjectIsLive && isForeground
    }
}

/// The one place `isIdleTimerDisabled` is written, and the claims on it.
@MainActor
final class ScreenWakeCoordinator {
    /// The app's instance. Suites build their own with a recording `apply`.
    static let shared = ScreenWakeCoordinator()

    /// Not `@Observable`, because nothing draws this.
    private(set) var isHoldingDisplayAwake = false

    private var claims: Set<UUID> = []
    private let apply: @MainActor (Bool) -> Void

    /// - Parameter apply: the seam the system write goes through. Defaults to
    ///   `UIApplication.shared.isIdleTimerDisabled`.
    init(apply: @escaping @MainActor (Bool) -> Void = ScreenWakeCoordinator.setSystemIdleTimerDisabled) {
        self.apply = apply
    }

    /// Records or withdraws `claim`'s request, and reconciles the display.
    /// Idempotent, so a caller can drive it from its body.
    func setClaim(_ claim: UUID, held: Bool) {
        if held {
            claims.insert(claim)
        } else {
            claims.remove(claim)
        }
        reconcile()
    }

    func releaseClaim(_ claim: UUID) {
        setClaim(claim, held: false)
    }

    /// Guarded, because this is a system call and nothing upstream filters a
    /// same-value set: it would otherwise be made once per GPS fix.
    private func reconcile() {
        let holding = !claims.isEmpty
        guard holding != isHoldingDisplayAwake else { return }
        isHoldingDisplayAwake = holding
        apply(holding)
    }

    static func setSystemIdleTimerDisabled(_ disabled: Bool) {
        #if os(iOS)
        UIApplication.shared.isIdleTimerDisabled = disabled
        #endif
    }
}

/// Holds the display awake while a screen's subject is live, the hiker has
/// asked for it, and the app is in front.
///
/// A `ViewModifier`, because `@AppStorage` and `scenePhase` invalidate the
/// view that declares them, and `isLive` a closure called in this body, so
/// that what it observes is not an input of the screen's.
private struct KeepScreenAwake: ViewModifier {
    let coordinator: ScreenWakeCoordinator
    let isLive: () -> Bool

    @AppStorage(.keepScreenAwake) private var enabled: Bool
    @Environment(\.scenePhase) private var scenePhase
    /// Identity for this screen's claim, stable for as long as the view is.
    @State private var claim = UUID()

    func body(content: Content) -> some View {
        let holds = ScreenWakePolicy.holdsDisplay(
            enabled: enabled,
            subjectIsLive: isLive(),
            isForeground: scenePhase == .active
        )
        return content
            .onChange(of: holds, initial: true) { _, held in
                coordinator.setClaim(claim, held: held)
            }
            .onDisappear {
                coordinator.releaseClaim(claim)
            }
    }
}

extension View {
    /// Keeps the display from dimming while `isLive` holds. See
    /// ``ScreenWakePolicy``.
    ///
    /// - Parameters:
    ///   - coordinator: whose idle timer. A suite passes its own.
    ///   - isLive: whether this screen's subject is happening. Evaluated in
    ///     the modifier's body, not in the calling screen's.
    func keepsScreenAwake(
        with coordinator: ScreenWakeCoordinator = .shared,
        while isLive: @escaping () -> Bool
    ) -> some View {
        modifier(KeepScreenAwake(coordinator: coordinator, isLive: isLive))
    }
}
