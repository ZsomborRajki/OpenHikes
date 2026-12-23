//
//  WatchCommandAnswer.swift
//  OpenHikesShared
//
//  What became of a button the watch pressed on the phone's recorder.
//
//  Only the phone can say a recording stopped. A command the watch got no
//  answer to ends the wait and carries a sentence for the hiker, but no
//  reading: an idle one made up here, stamped now, would win over the phone's
//  last, hide a hike still running there, and lift the guard that keeps the
//  watch from recording the same walk. Losing the phone is a separate signal,
//  reachability, which clears the reading.
//

import Foundation

public enum WatchCommandAnswer: Equatable, Sendable {
    /// The phone performed the command, or refused it, and said what its
    /// recorder is doing now.
    case answered(WatchCommandOutcome)
    /// No answer came back. `reason` is the watch's own sentence.
    case undelivered(commandID: UUID, reason: String)

    public var commandID: UUID {
        switch self {
        case .answered(let outcome): outcome.commandID
        case .undelivered(let commandID, _): commandID
        }
    }

    /// The sentence for the hiker, if the command did not do what it said.
    public var refusal: String? {
        switch self {
        case .answered(let outcome): outcome.refusal
        case .undelivered(_, let reason): reason
        }
    }

    /// The reading the watch should hold once this answer arrives over
    /// `current`. A failure to get an answer replaces nothing.
    public func reading(holding current: WatchPhoneRecording?) -> WatchPhoneRecording? {
        switch self {
        case .answered(let outcome): outcome.recording.reading(holding: current)
        case .undelivered: current
        }
    }
}

public extension WatchPhoneRecording {
    /// The reading the watch should hold once this one arrives over `current`:
    /// this one, unless it is older, because a push and a command's reply can
    /// cross.
    func reading(holding current: WatchPhoneRecording?) -> WatchPhoneRecording? {
        if let current, updatedAt < current.updatedAt { return current }
        return self
    }
}
