//
//  CommunitySend.swift
//  OpenHikes
//
//  What one send to the public database did, and where the form that made it
//  has got to, for both send forms.
//
//  **Neither says *published*.** An accepted send means that a record exists
//  and nobody has looked at it yet (``CommunityPublicationCheck``,
//  ``CommunityContributionCheck``).
//
//  **An upload whose review notice failed, or whose answer was lost, is a state
//  of its own.** Told it had been refused, a hiker would send it all again, so
//  the form offers only to finish (`CommunityQueueing.swift`).
//

import Foundation

/// What one attempt to send something to the public database did.
enum CommunitySendOutcome: Equatable {
    /// This attempt uploaded nothing, or what it uploaded is no longer there.
    case refused(CommunityFailure)
    /// Accepted. Not the same as published: nobody has looked at it yet.
    case submitted
    /// Uploaded, or it may have been, and the review queue has not been told.
    /// What is left uploads nothing
    /// (``CommunityUploadQueueing/finish(_:hike:transport:now:save:)``).
    case unfinished(CommunityFailure)
}

/// Where a send form is in the one-way trip from filling in to finished.
enum CommunitySendPhase: Equatable {
    /// ``CommunitySendOutcome/unfinished(_:)``, with the reason when this
    /// launch has one. `nil` is a form opened on something an *earlier* launch
    /// left like this.
    case awaitingQueue(CommunityFailure?)
    case editing
    case failed(CommunityFailure)
    /// An upload that was left unfinished is being finished. Not
    /// ``sending``, which would put the editable form back on screen.
    case finishing
    case sending
    case sent

    /// Where an outcome leaves the form.
    init(_ outcome: CommunitySendOutcome) {
        switch outcome {
        case .submitted: self = .sent
        case .refused(let failure): self = .failed(failure)
        case .unfinished(let failure): self = .awaitingQueue(failure)
        }
    }

    /// Whether a request is in flight, which is what every control on both
    /// forms disables itself against.
    var isSending: Bool {
        switch self {
        case .finishing, .sending: true
        case .awaitingQueue, .editing, .failed, .sent: false
        }
    }

    /// Whether the form is showing its outcome and not its fields, which turns
    /// *Cancel* into *Done*. True for an unfinished upload as well: there
    /// is nothing left to cancel.
    var hasFinished: Bool {
        switch self {
        case .sent, .awaitingQueue: true
        case .editing, .failed, .finishing, .sending: false
        }
    }
}
