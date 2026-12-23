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
//  **An upload whose review notice failed is a state of its own.** Told it had
//  been refused, a hiker would send it all again, so the form offers only to
//  finish (`CommunityQueueing.swift`).
//

import Foundation

/// What one attempt to send something to the public database did.
enum CommunitySendOutcome: Equatable {
    case refused(CommunityFailure)
    /// Accepted. Not the same as published: nobody has looked at it yet.
    case submitted
    /// Uploaded, and the review queue has not been told. Only the notice is
    /// left to send, which uploads nothing.
    case uploadedNotQueued(CommunityFailure)
}

/// Where a send form is in the one-way trip from filling in to finished.
enum CommunitySendPhase: Equatable {
    /// Uploaded and not yet in the review queue, with the reason when this
    /// launch has one. `nil` is a form opened on something an *earlier* launch
    /// left like this.
    case awaitingQueue(CommunityFailure?)
    case editing
    case failed(CommunityFailure)
    /// The notice of an upload that is already there is being sent. Not
    /// ``sending``, which would put the editable form back on screen.
    case finishing
    case sending
    case sent

    /// Where an outcome leaves the form.
    init(_ outcome: CommunitySendOutcome) {
        switch outcome {
        case .submitted: self = .sent
        case .refused(let failure): self = .failed(failure)
        case .uploadedNotQueued(let failure): self = .awaitingQueue(failure)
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
    /// *Cancel* into *Done*. True for an upload waiting on its notice as well:
    /// there is nothing left to cancel.
    var hasFinished: Bool {
        switch self {
        case .sent, .awaitingQueue: true
        case .editing, .failed, .finishing, .sending: false
        }
    }
}
