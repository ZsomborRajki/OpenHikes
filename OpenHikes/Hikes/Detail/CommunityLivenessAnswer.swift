//
//  CommunityLivenessAnswer.swift
//  OpenHikes
//
//  What the community button's two checks came back with, and what their alert
//  says about it.
//

import Foundation

/// What *Check Whether It's Still Live* or *Check Whether It's Still Waiting*
/// came back with. A check that throws is ``failed``.
enum CommunityLivenessAnswer: Equatable, Sendable {
    /// The question could not be put.
    case failed
    /// An upload that was waiting is no longer there. Never *rejected*: a
    /// decline and a withdrawal leave the same absence.
    case gone(CommunityUploadKind, submissionID: String)
    case live
    /// An upload that was waiting is live.
    case published(CommunityUploadKind)
    /// A listing that was seen once is no longer there.
    case takenDown
    case waiting(CommunityUploadKind)

    /// Whether the alert offers *Reset*. The other answers only tell.
    var offersReset: Bool {
        switch self {
        case .gone, .takenDown: true
        case .failed, .live, .published, .waiting: false
        }
    }

    var title: String {
        switch self {
        case .failed: String(localized: "Couldn’t check")
        case .gone(.route, _): String(localized: "No longer waiting for review")
        case .gone(.photos, _): String(localized: "Photos no longer waiting for review")
        case .live: String(localized: "Still published")
        case .published(.route): String(localized: "Published to the community")
        case .published(.photos): String(localized: "Photos published to this trail")
        case .takenDown: String(localized: "No longer published")
        case .waiting(.route): String(localized: "Waiting for review")
        case .waiting(.photos): String(localized: "Photos waiting for review")
        }
    }

    /// The two that offer *Reset* say what it does before it is tapped.
    var message: String {
        switch self {
        case .failed:
            String(localized: "Couldn’t reach the community list, so nothing changed. Try again when you’re online.")
        case .gone(.route, _):
            String(
                localized: """
                The copy you sent is no longer there. Your own hike hasn’t changed, \
                and resetting lets you share it again.
                """
            )
        case .gone(.photos, _):
            String(
                localized: """
                The copies you sent are no longer there. Your own photos haven’t changed, \
                and resetting lets you add photos to the trail again.
                """
            )
        case .live:
            String(localized: "This hike is still live, so you can add photos to it.")
        case .published(.route):
            String(localized: "Other hikers can find this hike now.")
        case .published(.photos):
            String(localized: "Other hikers can see these photos now.")
        case .takenDown:
            // The hiker cannot ask for the hike back afterwards.
            String(
                localized: """
                This hike isn’t in the community list any more. Resetting lets you \
                share it again, but forgets the details needed to ask for its removal.
                """
            )
        case .waiting(.route):
            String(localized: "This was sent and has not been published yet.")
        case .waiting(.photos):
            String(localized: "These photos were sent and have not been published yet.")
        }
    }
}
