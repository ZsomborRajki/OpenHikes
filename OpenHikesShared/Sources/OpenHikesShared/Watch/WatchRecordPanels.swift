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
    /// Whether an interrupted walk's Continue is there. It is refused while the
    /// phone records, as Start is.
    public let offersContinue: Bool

    /// - Parameter holdsUnkeptWalk: whether the watch has a walk that is not
    ///   kept yet, and that only this screen can keep. It stays in sight under
    ///   the phone's recording, which can go on for hours.
    public init(isPhoneRecording: Bool, isWatchRecording: Bool, holdsUnkeptWalk: Bool) {
        showsPhone = isPhoneRecording && !isWatchRecording
        showsWatch = !showsPhone || holdsUnkeptWalk
        offersContinue = !isPhoneRecording
    }
}
