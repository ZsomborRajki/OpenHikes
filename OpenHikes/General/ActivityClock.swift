//
//  ActivityClock.swift
//  OpenHikes
//

import SwiftUI

/// A recording's or a walk's clock, which ticks by itself while it runs and
/// stands still while it does not. It ticks through `Text(timerInterval:)`: no
/// body runs for it, and nothing ticks while it is not drawn, so it needs
/// neither a 1 Hz `TimelineView` nor a scene-phase gate.
///
/// Started from the figure handed in rather than from a start date: a
/// recording counts from a monotonic source wherever it has one
/// (``HikeRecorder/elapsedSeconds()``), and a walk leaves its pauses out.
///
/// A stopped clock is the same timer paused, because a formatter of its own
/// read `0:05:12` where the running clock had read `5:12`.
struct ActivityClock: View {
    let elapsed: TimeInterval
    let isRunning: Bool

    var body: some View {
        let now = Date.now
        let start = now.addingTimeInterval(-elapsed)
        Text(timerInterval: start...Date.distantFuture, pauseTime: isRunning ? nil : now, countsDown: false)
    }
}
