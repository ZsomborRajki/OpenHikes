//
//  HikeRecorder+Draft.swift
//  OpenHikes
//
//  Draft creation, device-local ownership, and deletion. A mirrored draft
//  may belong to another phone; automatic cleanup requires a local claim.
//

import CoreLocation
import Foundation
import OpenHikesData
import SwiftData

extension HikeRecorder {
    func ensureRecordingHike(
        sessionID: UUID,
        startedAt: Date
    ) throws(RecordingFailure) -> Hike {
        if let existing = try existingHike(sessionID: sessionID) {
            if existing.isRecording {
                try claimRecoveredDraft(existing)
                currentHike = existing
            }
            return existing
        }

        let hike = Hike(
            title: Self.defaultTitle(for: startedAt),
            distanceMeters: 0,
            id: sessionID,
            date: startedAt,
            tintHex: Hike.randomTintHex(),
            route: [],
            isRecording: true
        )
        container.mainContext.insert(hike)
        // The row is here already where the draft went missing, deleted on another
        // device or taken by a sign-out. It has the tiles saved for the draft.
        let earlierState = Result { try hike.resolveLocalState() }
        let wasOwned = hike.ownsRecordingDraft
        hike.ownsRecordingDraft = true
        do {
            try saveModelContext(container.mainContext)
            currentHike = hike
            return hike
        } catch {
            switch earlierState {
            case .success(let earlier?): earlier.ownsRecordingDraft = wasOwned
            case .success(nil): hike.deleteLocalState()
            // A read that failed does not say that there was none.
            case .failure: break
            }
            container.mainContext.delete(hike)
            throw .save.logging(error)
        }
    }

    /// Reached with a matching device-local journal, which is the evidence a
    /// draft needs before it can be claimed. The claim is saved even when the
    /// recovered session stays paused.
    private func claimRecoveredDraft(_ hike: Hike) throws(RecordingFailure) {
        do {
            let previousState = try hike.resolveLocalState()
            guard previousState?.ownsRecordingDraft != true else { return }
            hike.ownsRecordingDraft = true
            do {
                try saveModelContext(container.mainContext)
            } catch {
                if let previousState {
                    previousState.ownsRecordingDraft = false
                } else {
                    hike.deleteLocalState()
                }
                throw error
            }
        } catch {
            throw .save.logging(error)
        }
    }

    /// The draft of the recording `sessionID`, and never the hike it was saved
    /// as, which has the same id.
    func recordingDraft(sessionID: UUID) throws(RecordingFailure) -> Hike? {
        guard let hike = try existingHike(sessionID: sessionID), hike.isRecording else { return nil }
        return hike
    }

    /// The name the hiker gave the draft, which can have come from another
    /// device. Read from the store, because a draft that a refused save left
    /// with unsaved changes hears of no other context's save.
    func givenName(of draft: Hike) -> String? {
        guard let row = try? SelectedLine.fetchHike(ModelContext(container), draft.persistentModelID) else {
            return draft.customName
        }
        return row.customName
    }

    func deleteRecordingHike(sessionID: UUID?) throws(RecordingFailure) {
        guard let sessionID, let hike = try recordingDraft(sessionID: sessionID) else { return }
        // Deleted as a saved hike is, sidecar and photo files included: the
        // camera attaches photos to a draft, and `AutoSaveController` files
        // browsed tiles under it.
        do {
            try HikeDeletion.delete([hike], store: photoStore, save: saveModelContext)
        } catch {
            throw .save.logging(error)
        }
    }

    /// The drafts this phone holds a positive claim on, fetched afresh. The
    /// journal is device-local and the drafts are mirrored, so another phone
    /// may still be recording into any other.
    func ownedRecordingDrafts() throws(RecordingFailure) -> [Hike] {
        do {
            let owned = try container.mainContext.fetch(FetchDescriptor<HikeLocalState>(
                predicate: #Predicate { $0.ownsRecordingDraft }
            ))
            let ownedIDs = Set(owned.map(\.hikeID))
            return try container.mainContext
                .fetch(FetchDescriptor<Hike>(predicate: #Predicate { $0.isRecording }))
                .filter { ownedIDs.contains($0.id) }
        } catch {
            throw .save.logging(error)
        }
    }

    func deleteOrphanedRecordingHikes(
        except sessionID: UUID? = nil
    ) throws(RecordingFailure) {
        let orphans = try ownedRecordingDrafts().filter { $0.id != sessionID }
        guard !orphans.isEmpty else { return }

        if let currentHike,
           orphans.contains(where: { $0.id == currentHike.id }) {
            self.currentHike = nil
        }
        // One commit for the whole sweep, and nothing erased until it lands.
        do {
            try HikeDeletion.delete(orphans, store: photoStore, save: saveModelContext)
        } catch {
            throw .save.logging(error)
        }
    }

    /// Where a photo the camera says it took at `shutter` stands on this walk:
    /// see ``PhotoTrailAnchor/recordingCoordinate(atShutter:recent:latest:)``.
    /// Never read by a body: both stores it reads are unobserved.
    func photoCoordinate(atShutter shutter: Date?) -> CLLocationCoordinate2D? {
        PhotoTrailAnchor.recordingCoordinate(
            atShutter: shutter,
            recent: recentFixes.points,
            latest: lastAcceptedPoint
        )
    }
}
