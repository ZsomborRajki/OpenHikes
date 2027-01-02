//
//  CommunityLivenessAnswer.swift
//  OpenHikes
//
//  What the community button's two checks came back with, what their alert says
//  about it, and what its *Reset* does.
//

import Foundation
import OpenHikesData
import SwiftData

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
    case takenDown(submissionID: String)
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
                This hike isn’t in the community list anymore. Resetting lets you \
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

// MARK: - The checks

extension CommunityLivenessAnswer {
    /// Spends one request on whether a published hike's listing is still
    /// there, and more only when it is not and this device sent another copy.
    ///
    /// - Returns: `nil` when the hike stopped being published while the request
    ///   was in flight. The menu has already been rebuilt.
    static func forListing(of hike: Hike, transport: any CommunityPublishing) async -> Self? {
        do {
            switch try await CommunityPublicationCheck.liveness(of: hike, transport: transport) {
            case .live: return .live
            case .takenDown(let submissionID):
                return try await orSecondCopy(
                    .takenDown(submissionID: submissionID),
                    about: submissionID,
                    of: hike,
                    published: .live,
                    transport: transport
                )
            case .notPublished: return nil
            }
        } catch {
            return .failed
        }
    }

    /// Spends up to two requests on where a waiting upload has got to, and more
    /// as ``forListing(of:transport:)`` does.
    ///
    /// - Returns: `nil` when it stopped waiting meanwhile, for the reason
    ///   ``forListing(of:transport:)`` gives.
    static func forWaiting(
        _ kind: CommunityUploadKind,
        on hike: Hike,
        transport: any CommunityPublishing
    ) async -> Self? {
        do {
            switch try await CommunityWaitingCheck.standing(of: kind, hike: hike, transport: transport) {
            case .gone(let submissionID):
                let gone = Self.gone(kind, submissionID: submissionID)
                guard kind == .route else { return gone }
                return try await orSecondCopy(
                    gone,
                    about: submissionID,
                    of: hike,
                    published: .published(.route),
                    transport: transport
                )
            case .notWaiting: return nil
            case .published: return .published(kind)
            case .waiting: return .waiting(kind)
            }
        } catch {
            return .failed
        }
    }

    /// `gone`, or what became of a second copy of the hike, which then has the
    /// columns (``CommunitySecondCopy``). Asked before *Reset* is offered,
    /// because *Reset* says that the hike can be shared again.
    ///
    /// - Returns: `nil` when the hike stopped naming `submissionID` meanwhile.
    private static func orSecondCopy(
        _ gone: Self,
        about submissionID: String,
        of hike: Hike,
        published: Self,
        transport: any CommunityPublishing
    ) async throws -> Self? {
        if try await CommunitySecondCopy.takeUp(on: hike, insteadOf: submissionID, transport: transport) {
            return hike.communityListingID == nil ? .waiting(.route) : published
        }
        guard hike.isAttached, hike.communitySubmissionID == submissionID else { return nil }
        return gone
    }
}

// MARK: - Reset

extension CommunityLivenessAnswer {
    /// Forgets the upload that is gone.
    ///
    /// - Returns: `false` when it could not be done: the save was refused, or
    ///   this device's own row could not be read. A hike that is gone or has
    ///   nothing left to forget, as one reset or shared again on another device
    ///   has, is no such case: *Couldn’t reset* would be untrue of it.
    func reset(_ hike: Hike, save: (ModelContext) throws -> Void = Self.save) -> Bool {
        switch self {
        case let .gone(kind, submissionID):
            CommunityWaitingCheck.forget(kind, submissionID: submissionID, of: hike, save: save)
                || !kind.isWaiting(for: submissionID, on: hike)
        case .takenDown(let submissionID):
            CommunityPublicationCheck.forgetPublication(hike, submissionID: submissionID, save: save)
                || !hike.isAttached
                || hike.communitySubmissionID != submissionID
        case .failed, .live, .published, .waiting:
            true
        }
    }

    /// `--ui-test-refuse-publication-reset` refuses the save.
    private static var save: (ModelContext) throws -> Void {
        #if DEBUG
        if AppLaunchEnvironment.launch.refusesPublicationReset {
            return { _ in throw CocoaError(.fileWriteUnknown) }
        }
        #endif
        return { try $0.save() }
    }
}
