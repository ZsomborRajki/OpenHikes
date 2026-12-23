//
//  Text+RunningClock.swift
//  OpenWidget
//

import SwiftUI

nonisolated extension Text {
    /// A clock counting up from `start`, which the system ticks with no
    /// reload and no update from the app. The range has to have an end, and
    /// no hike lasts a week.
    init(countingUpFrom start: Date) {
        let end = start.addingTimeInterval(60 * 60 * 24 * 7)
        self.init(timerInterval: start...end, countsDown: false)
    }
}
