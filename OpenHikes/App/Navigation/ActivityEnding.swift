//
//  ActivityEnding.swift
//  OpenHikes
//
//  What a Stop or an End came to, for the view that owns the sheet's path.
//
//  A recording is stopped, and a walk ended, from its own screen's bar or from
//  ``MapActivityCapsule``, and neither owns the sheet's navigation stack. So
//  the question each asks ends in a message, which ``OpenHikesView`` reads
//  from its own task: see ``EventFeed``.
//
//  Identifiers rather than models, because a `@Model` is not `Sendable`. A row
//  that has gone meanwhile is a message with nothing to open.
//

import Foundation

nonisolated enum ActivityEnding: Equatable, Sendable {
    /// The recording was thrown away, with its draft when it had one.
    case recordingDiscarded(hikeID: UUID?)
    /// The recording was saved as this hike.
    case recordingSaved(hikeID: UUID)
    /// The walk along this hike was ended and kept as this walk.
    case walkKept(hikeID: UUID, walkID: UUID)
}
