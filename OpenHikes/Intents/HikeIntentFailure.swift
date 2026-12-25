//
//  HikeIntentFailure.swift
//  OpenHikes
//
//  Everything an intent can refuse to do, and the sentence it refuses with.
//
//  Apart from ``RecordingFailure``, which says why the *recorder* stopped. This
//  says why the *request* could not be met, and some of its cases are answers
//  and not failures. Every string here is read out loud.
//

import AppIntents
import Foundation

nonisolated enum HikeIntentFailure: LocalizedError, Equatable, Sendable {
    case alreadyRecording
    /// The last recording is still being written, or an interrupted one is still
    /// being recovered.
    case busyFinishing
    /// Asked to stop a recording that could not be read for the moment. It goes
    /// on, because there may be a walk in it (``RecordingStopStep/couldNotRead``).
    case couldNotReadRecording
    /// Stopping ended in something the recorder has no word for. The error's own
    /// text is logged where it is caught.
    case couldNotSave
    /// One hike that is not in the library.
    case hikeNotFound
    /// A start that is waiting on location the hiker has not given: asked for
    /// again while another Start waits on the prompt, or withdrawn because its
    /// intent was cancelled first. A Pause is refused with it too, because there
    /// is no recording to pause until the hiker answers.
    ///
    /// The whole sentence is the description, because the watch shows the
    /// description alone.
    case needsLocationPermission
    case noActiveRecording
    /// The library is empty.
    case noHikesYet
    /// The library holds hikes, but none has been walked: drawn lines, trails
    /// saved from the community, a GPX with no clock.
    case nothingWalkedYet
    case notPaused
    /// The recorder refused, in its own words.
    case recording(RecordingFailure)
    /// Asked to stop a recording with no line that holds photographs or places.
    /// Ending it would throw them away, which only the recording screen can ask
    /// about (``RecordingStopStep/confirmDiscard``), so it is left as it was.
    ///
    /// The whole sentence is the description, as for
    /// ``needsLocationPermission``.
    case recordingNeedsDiscardChoice
    /// An interrupted recording that cannot be read, which nothing may start
    /// over and only the recording screen can discard.
    ///
    /// The whole sentence is the description, as for
    /// ``needsLocationPermission``.
    case recordingUnreadable
    /// The store could not be read. The error's own text is logged.
    case storage
    /// Asked to start a recording while a walk is under way along `trail`, which
    /// only the hiker may end, on the screen.
    ///
    /// The whole sentence is the description: "You're hiking X." alone does not
    /// say that nothing started.
    case walking(trail: String)

    var errorDescription: String? {
        switch self {
        case .busyFinishing: String(localized: "OpenHikes is still finishing your last recording.")
        case .couldNotReadRecording: String(localized: "Your recording can’t be read right now.")
        case .couldNotSave: String(localized: "Your hike couldn’t be saved.")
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
        case .recordingUnreadable: String(
            localized: "Your interrupted recording can’t be read right now. Open OpenHikes to try again or discard it."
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
            .needsLocationPermission, .recordingNeedsDiscardChoice, .recordingUnreadable, .walking:
            nil
        case .busyFinishing, .couldNotReadRecording: String(localized: "Try again in a moment.")
        case .recording(let failure): failure.recoverySuggestion
        // Fixed, because SwiftData's own words are a developer's.
        case .couldNotSave, .storage: String(localized: "Open OpenHikes to check on your hikes.")
        }
    }
}

/// What the system reads out when an intent throws. It ignores `LocalizedError`,
/// so without this Siri says only that there was a problem.
nonisolated extension HikeIntentFailure: CustomLocalizedStringResourceConvertible {
    var localizedStringResource: LocalizedStringResource {
        let reason = errorDescription ?? String(localized: "Something went wrong.")
        guard let recoverySuggestion else { return "\(reason)" }
        return "\(reason) \(recoverySuggestion)"
    }
}
