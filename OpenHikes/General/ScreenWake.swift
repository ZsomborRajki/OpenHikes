//
//  ScreenWake.swift
//  OpenHikes
//
//  Whether the display is kept on. The switch is off by default, because the
//  display is the largest single consumer on the device, and nothing
//  measurable tells a hiker reading the map from an unlocked phone in a pocket.
//

import SwiftUI
import UIKit

/// Whether the display is kept on. Apart from the view, so that a suite can
/// hold the truth table.
nonisolated enum ScreenWakePolicy {
    /// - Parameters:
    ///   - enabled: the hiker's switch, ``SettingsSwitch/keepScreenAwake``.
    ///   - isUnderWay: whether there is a recording or a walk.
    ///   - isForeground: whether anyone can see the app.
    static func holdsDisplay(
        enabled: Bool,
        isUnderWay: Bool,
        isForeground: Bool
    ) -> Bool {
        enabled && isUnderWay && isForeground
    }
}

/// The part of `UIApplication` the display is kept on through, so that a suite
/// never writes the real one.
@MainActor
protocol IdleTimerSetting: AnyObject {
    var isIdleTimerDisabled: Bool { get set }
}

extension UIApplication: IdleTimerSetting {}

/// Keeps the display on during a recording or a walk, whatever screen is up,
/// and draws nothing. The one place `isIdleTimerDisabled` is written.
///
/// At the root, in `OpenHikesView`'s background, and a view of its own, so
/// that what it reads is not an input of the root's body.
struct ScreenWake: View {
    let recorder: HikeRecorder
    let walk: TrailWalkSession
    let settings: StoredSettings
    var idleTimer: any IdleTimerSetting = UIApplication.shared

    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        let holds = ScreenWakePolicy.holdsDisplay(
            enabled: settings.keepsScreenAwake,
            isUnderWay: Self.isUnderWay(recorder: recorder, walk: walk),
            isForeground: scenePhase == .active
        )
        Color.clear
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
            .onChange(of: holds, initial: true) { _, holds in
                idleTimer.isIdleTimerDisabled = holds
            }
    }

    /// `isActive` and not `isCapturingFixes`, because a hiker who paused to
    /// work out where they are is the one asking for the screen to stay on. A
    /// journal that cannot be read is active too, and no recording is running.
    ///
    /// Reads nothing that moves with a fix.
    static func isUnderWay(recorder: HikeRecorder, walk: TrailWalkSession) -> Bool {
        walk.walkedHikeID != nil || (
            recorder.isActive && !recorder.isJournalUnreadable
                && (recorder.phase != .recovering || recorder.sessionStartedAt != nil)
        )
    }
}
