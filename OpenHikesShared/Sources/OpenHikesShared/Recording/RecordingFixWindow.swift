//
//  RecordingFixWindow.swift
//  OpenHikesShared
//
//  The earliest moment a fix can have been taken and still belong to the
//  recording it is delivered to, on the watch and on the phone alike.
//
//  The first delivery after `startUpdatingLocation()` can be the last position
//  the device had cached, and a cached fix is not the walk's: kept, it would
//  add the gap to the next fix to the walk's time and distance. A resume moves
//  the window, because a fix taken during the pause can still be delivered
//  after it, and would count the rest of the pause as walking. A late batch
//  taken since the window opened is kept.
//
//  Consulted by the recorder and not by the accumulator, because a journal is
//  replayed into that, and says nothing of when each leg opened. It guards the
//  live feed only: the phone's widget fixes merge by another path.

import Foundation

/// When fixes started counting for the leg of a recording now running.
public struct RecordingFixWindow: Sendable, Equatable {
    /// The first moment a fix may have been taken at and still be kept.
    public private(set) var opensAt: Date

    /// A window opening when a recording starts, or when one carries on.
    public init(opensAt: Date) {
        self.opensAt = opensAt
    }

    /// Moves the window to a resume.
    ///
    /// Never backwards: a resume the clock places before the window already
    /// opened would admit fixes the earlier opening refused.
    public mutating func reopen(at date: Date) {
        opensAt = max(opensAt, date)
    }

    /// Whether a fix taken at `timestamp` belongs to this recording.
    public func admits(_ timestamp: Date) -> Bool {
        timestamp >= opensAt
    }
}
