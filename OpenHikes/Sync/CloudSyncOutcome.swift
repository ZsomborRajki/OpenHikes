//
//  CloudSyncOutcome.swift
//  OpenHikes
//
//  One mirroring event, reduced to which event it was and what the settings row
//  can say about it. The filter is the part that matters: which CloudKit errors
//  are worth telling a hiker about.
//

import CloudKit
import CoreData
import Foundation

/// One mirroring event as the settings row hears of it.
///
/// Mirroring posts an event as it begins and again as it ends, and nothing
/// promises that one ends before the next begins. So its identifier matches an
/// end to its beginning (``CloudSyncStatus``). That two do overlap has not been
/// seen on a device.
nonisolated struct CloudSyncEvent: Equatable, Sendable {
    let pass: CloudSyncPass
    let outcome: CloudSyncOutcome

    init(pass: CloudSyncPass, outcome: CloudSyncOutcome) {
        self.pass = pass
        self.outcome = outcome
    }

    /// `nil` for a notification that carries no event.
    init?(notification: Notification) {
        let key = NSPersistentCloudKitContainer.eventNotificationUserInfoKey
        guard let event = notification.userInfo?[key]
            as? NSPersistentCloudKitContainer.Event
        else { return nil }
        self.init(event: event)
    }

    init(event: NSPersistentCloudKitContainer.Event) {
        self.init(
            pass: CloudSyncPass(id: event.identifier, startDate: event.startDate),
            outcome: CloudSyncOutcome(
                type: event.type,
                hasEnded: event.endDate != nil,
                error: event.error
            )
        )
    }
}

/// The identifier an event's beginning and end are both posted under, and when
/// it began. The date places an end whose beginning was never heard, as when
/// setup was running before the observer was attached: see ``CloudSyncStatus``.
nonisolated struct CloudSyncPass: Equatable, Sendable {
    let id: UUID
    let startDate: Date
}

nonisolated enum CloudSyncOutcome: Equatable, Sendable {
    /// A setup, import or export started. Setup counts, because on a first
    /// launch it is the longest of the three, and the row would otherwise say
    /// "Synced with iCloud" over an empty list.
    case began
    /// Something waiting will not fix.
    case failed(String)
    /// An import finished, and nothing failed. One with nothing to carry
    /// counts: this device and iCloud agreed when it ended.
    case imported
    /// Setup finished, and nothing failed. Not a sync: it can finish before the
    /// first import begins, so it earns no "Last synced" time. An event of a
    /// kind this build does not know ends here too.
    case setUpFinished
    /// An export finished, and nothing failed. It says nothing of what iCloud
    /// holds and this device does not.
    case succeeded
    /// Something that clears itself: see ``isTransient(_:)``.
    case transientFailure(String)

    /// Over what an event carries, because a suite cannot construct an `Event`.
    init(type: NSPersistentCloudKitContainer.EventType, hasEnded: Bool, error: (any Error)?) {
        // Posted again, with an end date, when it finishes.
        guard hasEnded else {
            self = .began
            return
        }
        guard let error else {
            switch type {
            case .import: self = .imported
            case .export: self = .succeeded
            case .setup: self = .setUpFinished
            @unknown default: self = .setUpFinished
            }
            return
        }
        self = Self.isTransient(error)
            ? .transientFailure(error.localizedDescription)
            : .failed(Self.reason(for: error))
    }

    /// What the settings row says under *Sync Problem*.
    ///
    /// CloudKit's own description, except for a full iCloud account, which a
    /// hiker can act on. CloudKit's words for that are untranslated, and inside
    /// a partial failure only `Partial Failure`.
    static func reason(for error: any Error) -> String {
        guard isStorageFull(error) else { return error.localizedDescription }
        return String(localized: "Your iCloud storage is full. Free up space to keep syncing your hikes.")
    }

    /// Whether the hiker's iCloud account has no room left.
    ///
    /// One item is enough inside a partial failure, unlike in
    /// ``isTransient(_:)``: the batch's other items come back as
    /// `batchRequestFailed`, which only says that the batch went down with
    /// them.
    static func isStorageFull(_ error: any Error) -> Bool {
        guard let ckError = error as? CKError else { return false }
        if ckError.code == .partialFailure {
            return ckError.partialErrorsByItemID?.values.contains { isStorageFull($0) } ?? false
        }
        return ckError.code == .quotaExceeded
    }

    /// Whether mirroring clears this error itself, so that there is nothing for
    /// the hiker to do. Two kinds:
    ///
    /// - CloudKit's own retry vocabulary: no connection, a busy or rate-limited
    ///   service, a cancelled request.
    /// - The record zone gone from under the store: `zoneNotFound`,
    ///   `userDeletedZone` and `changeTokenExpired`. Core Data answers these by
    ///   dropping its mirroring metadata and uploading the store again. A hiker
    ///   gets here by deleting the app's data from iCloud, and a developer by
    ///   installing a debug build over one from TestFlight, because the two use
    ///   different CloudKit environments.
    ///
    /// Anything else is reported: an unknown error is likelier a full account
    /// or a schema the container refuses, and neither improves by waiting.
    static func isTransient(_ error: any Error) -> Bool {
        guard let ckError = error as? CKError else { return false }
        // The wrapper of a batch operation says nothing itself: what went wrong
        // is one error per item inside it. The zone errors above arrive this
        // way, because mirroring fetches every zone in one operation.
        if ckError.code == .partialFailure {
            guard let partial = ckError.partialErrorsByItemID, !partial.isEmpty else {
                return false
            }
            return partial.values.allSatisfy { isTransient($0) }
        }
        return selfHealingCodes.contains(ckError.code)
    }

    private static let selfHealingCodes: Set<CKError.Code> = [
        .networkUnavailable,
        .networkFailure,
        .serviceUnavailable,
        .requestRateLimited,
        .zoneBusy,
        .operationCancelled,
        .zoneNotFound,
        .userDeletedZone,
        .changeTokenExpired,
    ]
}
