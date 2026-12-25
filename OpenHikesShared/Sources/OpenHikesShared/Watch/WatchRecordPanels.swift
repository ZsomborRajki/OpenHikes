//
//  WatchRecordPanels.swift
//  OpenHikesShared
//
//  What the watch's Record screen shows: the phone's recording, the watch's
//  own, or the first above the second.
//
//  The phone's comes before an idle watch, or a Start button would invite a
//  second hike. The watch's own recording comes before the phone's, because
//  this screen is the only place it can be paused or stopped. The two can
//  overlap: the phone is never told of a watch recording, so nothing stops it
//  from starting one of its own.
//

import Foundation

public struct WatchRecordPanels: Equatable, Sendable {
    public let showsPhone: Bool
    public let showsWatch: Bool
    /// Whether the watch's own panel may offer to record, by Continue or in
    /// words: the watch begins no recording while the phone has one.
    public let offersRecording: Bool

    public init(isPhoneRecording: Bool, watch phase: WatchRecordingPhase) {
        showsPhone = isPhoneRecording && !phase.isActive
        showsWatch = !showsPhone || phase.awaitsTheHiker
        offersRecording = !isPhoneRecording
    }
}

private extension WatchRecordingPhase {
    /// Whether the hiker has still to answer for a walk that is over, or to see
    /// what became of a recording. Only this screen asks and says it, and the
    /// phone's recording can go on for hours.
    ///
    /// While a walk is written or read as well, or a Try Again that fails would
    /// take its panel away and bring it back.
    var awaitsTheHiker: Bool {
        switch self {
        case .saving, .checkingJournal, .saved, .unsaved, .interrupted, .unreadableJournal, .failed: true
        case .idle, .preparing, .recording, .paused: false
        }
    }
}
