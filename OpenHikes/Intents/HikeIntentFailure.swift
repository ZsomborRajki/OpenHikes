//
//  HikeIntentFailure.swift
//  OpenHikes
//
//  Everything an intent can refuse to do, and the sentence it refuses with.
//
//  Separate from ``RecordingFailure`` rather than an alias for it: the two
//  answer different questions. A `RecordingFailure` says why the *recorder*
//  stopped; this says why the *request* could not be honoured, and half of its
//  cases — no recording running, nothing recorded yet — are not failures of
//  anything, merely answers the hiker has to hear.
//

import AppIntents
import Foundation

nonisolated enum HikeIntentFailure: LocalizedError, Equatable, Sendable {
    /// Asked to start a recording while one is already running.
    case alreadyRecording
    /// The last recording is still being written, or an interrupted one is
    /// still being recovered. Both are brief, and both are states in which
    /// starting a new hike would silently do nothing.
    case busyFinishing
    /// Stopping ended in something the recorder does not have a word for. The
    /// underlying text is logged where it is caught rather than carried here:
    /// every string this enum holds is read out loud.
    case couldNotSave
    /// Asked about one hike that is not in the library. Not ``noHikesYet``,
    /// which is about the library and not about a hike in it.
    case hikeNotFound
    /// A start that is waiting on location the hiker has not given. Asked
    /// for from somewhere that cannot put the prompt up — the watch — while
    /// the phone has never been asked, or holds only approximate location;
    /// asked for again while another Start waits on that prompt; or a Start
    /// whose intent was cancelled before the prompt, or the precision sheet,
    /// was answered, and which was withdrawn with it. Nothing was started,
    /// and the hiker is told why rather than told it began. A Pause asked
    /// for while a Start waits on either is refused with it too: there is
    /// no recording to pause until the hiker answers.
    ///
    /// The whole sentence is the description, for the reason
    /// ``walking(trail:)`` gives: the watch shows the description alone.
    case needsLocationPermission
    /// Asked to stop, pause or report on a recording that is not running.
    case noActiveRecording
    /// Nothing has been recorded or imported yet.
    case noHikesYet
    /// The library holds hikes, but none of them has been walked: drawn
    /// lines, trails saved from the community, a GPX with no clock. Not
    /// ``noHikesYet``, whose sentence the library would contradict.
    case nothingWalkedYet
    /// Asked to resume one that is not paused.
    case notPaused
    /// The recorder refused, in its own words.
    case recording(RecordingFailure)
    /// Asked to stop a recording too short to save that holds photographs or
    /// places. Ending it would throw them away, which the recording screen
    /// asks about first (``RecordingStopStep/confirmDiscard``), and Siri, the
    /// control and the watch cannot ask. So it is left as it was.
    ///
    /// The whole sentence is the description, for the reason ``walking(trail:)``
    /// gives: the watch shows the description alone.
    case recordingNeedsDiscardChoice
    /// The store could not be read. Carries nothing for the same reason
    /// ``couldNotSave`` does not.
    case storage
    /// The hiker's calendar could not name the day being asked about. Not a
    /// store failure — nothing was read — and so not ``storage``, whose
    /// sentence would say otherwise.
    case unknownDay
    /// Asked to start a recording while a walk is under way along `trail`.
    /// A hiker walks or records, never both, and ending a walk is the
    /// hiker's call to make on the screen, not Siri's or the watch's.
    ///
    /// The whole sentence is the description, with no recovery suggestion:
    /// the watch shows the description alone, and "You're hiking X." on its
    /// own does not say that nothing started, or what to do instead.
    case walking(trail: String)

    var errorDescription: String? {
        switch self {
        case .busyFinishing: String(localized: "OpenHikes is still finishing your last recording.")
        case .couldNotSave: String(localized: "Your hike couldn’t be saved.")
        case .unknownDay: String(localized: "OpenHikes couldn’t work out which day that is.")
        case .noActiveRecording: String(localized: "OpenHikes isn’t recording a hike right now.")
        case .alreadyRecording: String(localized: "OpenHikes is already recording a hike.")
        case .walking(let trail): String(
            localized: "You’re hiking \(trail). End the hike in OpenHikes to start recording."
        )
        case .notPaused: String(localized: "That hike isn’t paused.")
        case .needsLocationPermission: String(localized: "OpenHikes needs your location before it can record a hike.")
        case .recordingNeedsDiscardChoice: String(
            localized: """
                Your recording is too short to save, but it has photos or places on it. \
                Open OpenHikes to discard it or keep recording.
                """
        )
        case .recording(let failure): failure.errorDescription
        case .hikeNotFound: String(localized: "That hike isn’t in OpenHikes any more.")
        case .noHikesYet: String(localized: "There aren’t any hikes in OpenHikes yet.")
        case .nothingWalkedYet: String(localized: "You haven’t walked any of your hikes yet.")
        case .storage: String(localized: "Your hikes couldn’t be read.")
        }
    }

    var recoverySuggestion: String? {
        switch self {
        case .alreadyRecording, .hikeNotFound, .noActiveRecording, .notPaused, .noHikesYet, .nothingWalkedYet,
            .needsLocationPermission, .recordingNeedsDiscardChoice, .unknownDay, .walking:
            nil
        case .busyFinishing: String(localized: "Try again in a moment.")
        case .recording(let failure): failure.recoverySuggestion
        // Fixed rather than the store's own words: what SwiftData has to say
        // about a failed fetch is a sentence for a developer, and this one is
        // spoken. It is logged in `HikeIntentCoordinator.fetch(_:)` instead.
        case .couldNotSave, .storage: String(localized: "Open OpenHikes to check on your hikes.")
        }
    }
}

/// What the system reads out when an intent throws.
///
/// `AppIntents` renders a thrown error through this conformance and ignores
/// `LocalizedError` — so without it, every refusal above reaches Siri as the
/// framework's own generic "there was a problem" line.
nonisolated extension HikeIntentFailure: CustomLocalizedStringResourceConvertible {
    var localizedStringResource: LocalizedStringResource {
        let reason = errorDescription ?? String(localized: "Something went wrong.")
        guard let recoverySuggestion else { return "\(reason)" }
        return "\(reason) \(recoverySuggestion)"
    }
}
