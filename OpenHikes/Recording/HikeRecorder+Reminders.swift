//
//  HikeRecorder+Reminders.swift
//  OpenHikes
//
//  The recorder's half of the movement reminders: what a pause does with the
//  sensors, and what a launch does with a pause it found in the journal. What
//  a pause may spend is *Energy policies in force* in AGENTS.md.
//

import CoreLocation
import Foundation

extension HikeRecorder {
    /// Everything off except whatever can still notice the hiker setting off
    /// again, for a recording that is paused.
    ///
    /// Called from the journal queue once the pause is durably written, so
    /// that a crash between the two cannot lose the pause's boundary.
    ///
    /// The controller is asked here, because an answer from before the journal
    /// write is stale: a hiker refuses the notification prompt in exactly
    /// those seconds.
    func parkLocationSensors() {
        hasParkedPausedSensors = true
        elevationSource?.stop()
        motionSource?.stop()
        guard movementReminders?.isWatchingPausedRecording == true else {
            source.stopRecordingUpdates()
            return
        }
        source.startMovementWatch()
    }

    /// This pause has stopped being watched: the hiker turned reminders off,
    /// or iOS said they cannot be delivered.
    ///
    /// The controller sees neither guard's condition: a switch flipped during
    /// a running recording must not park its sensors, and a pause whose
    /// journal write has not landed is parked by that.
    func stopWatchingPausedRecording() {
        guard phase == .paused, hasParkedPausedSensors else { return }
        parkLocationSensors()
    }

    /// Re-establishes, or clears, a pause's watch on a launch that found one
    /// in the journal. A launch that does not watch has to say so, because
    /// significant-change monitoring outlives the process that armed it: see
    /// ``RecordingLocationSource/stopMovementWatch()``.
    func rearmPausedMovementWatch(at coordinate: CLLocationCoordinate2D?) {
        let watches = movementReminders?.recordingDidPause(
            at: coordinate,
            on: clock()
        ) ?? false
        hasParkedPausedSensors = true
        // Without access nothing would be delivered, and the watch would open
        // a background session for it.
        if watches, source.authorization == .authorized {
            source.startMovementWatch()
        } else {
            source.stopMovementWatch()
        }
    }
}
