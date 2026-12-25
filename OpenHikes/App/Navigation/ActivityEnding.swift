//
//  ActivityEnding.swift
//  OpenHikes
//
//  What a Stop or an End came to, or a walk that finished its trail with
//  neither, for the view that owns the sheet's path.
//
//  A recording is stopped, and a walk ended, from its own screen's bar or from
//  ``MapActivityCapsule``, and a walk finishes on a fix. None of them owns the
//  sheet's navigation stack. So each ends in a message, which ``OpenHikesView``
//  reads from its own task: see ``EventFeed``.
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
    /// The walk along this hike reached its trail's end by itself, and was
    /// kept as this walk. Nobody asked for it, so it replaces no screen: see
    /// ``SheetPresentation/hasRoomForFinishedWalk(along:under:browsingCommunity:)``.
    case trailFinished(hikeID: UUID, walkID: UUID)
    /// The walk along this hike was ended and kept as this walk.
    case walkKept(hikeID: UUID, walkID: UUID)
}
