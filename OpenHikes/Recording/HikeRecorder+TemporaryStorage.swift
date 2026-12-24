//
//  HikeRecorder+TemporaryStorage.swift
//  OpenHikes
//
//  A recording on a launch that could not open the saved hikes. What Stop
//  saves there is gone with the launch, so the journal stays, ended, and the
//  next launch that opens them saves the walk from it, as it does any walk
//  whose app ended between Stop and the save.
//

import Foundation
import OpenHikesData
import os

extension HikeRecorder {
    /// Refuses a Start while the journal still holds a finished walk, which a
    /// new recording would replace. The recording screen says why.
    ///
    /// Asked before a walk along a trail is ended for the recording, too:
    /// ended first, it would have none to go into.
    func refusesStartOverKeptWalk() -> Bool {
        guard keptForNextLaunch != nil, !isActive else { return false }
        fail(.lastRecordingUnsaved, endLocationUpdates: false, endsActivity: false)
        return true
    }

    /// Whether the recording can hold photographs or places this launch cannot
    /// see: they are on its draft, in the store that did not open. A recording
    /// begun in this launch has all of its own here.
    var mayHoldUnseenKeepsakes: Bool {
        !storageIsDurable && sessionID != nil && sessionUptimeBase == nil
    }

    /// Lets go of the kept walk once the hiker deletes the hike this launch
    /// shows it as, or the next launch would bring it back.
    ///
    /// Start is free again even where the journal could not be removed: the
    /// refusal would name a hike that is no longer in the list.
    func discardKeptWalk(ofDeletedHike hikeID: UUID) async {
        guard keptForNextLaunch == hikeID, let journal else { return }
        do {
            try await journal.discard()
        } catch {
            Self.logger.error(
                "A deleted hike's recording could not be removed: \(error.localizedDescription, privacy: .public)"
            )
        }
        keptForNextLaunch = nil
    }
}
