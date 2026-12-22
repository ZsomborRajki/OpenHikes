//
//  OfflineCountryTransfers.swift
//  OpenHikes
//
//  Which session task a country file's callbacks are taken from (#1659).
//  Cancelling an area and downloading it again asks for the same files of
//  the same build under the same key, and the cancelled task can still
//  report, finish or end after its replacement has begun, or after the
//  replacement has ended. Its callbacks touch nothing of the replacement's:
//  no staging, no progress, no completion bookkeeping and no event.
//
//  A file's owner is the task this launch last started for it, and it stays
//  the owner once it has ended, so a task it replaced is still told apart
//  from it. A file this launch has started nothing for is an earlier
//  launch's, whose tasks are taken as they come, unless a cancel has ended
//  its area since, or ended that one file: then nothing of the area, or of
//  the file, is taken until a task is started for it again. A background
//  session gives a new task an
//  identifier none of its tasks has, an earlier launch's included, even
//  one that finished while the app was away and has yet to say so (watched
//  on an iOS 27.2 simulator and on macOS), so an earlier launch's task is
//  never taken for this launch's.
//
//  A value, so the session's callbacks decide and record under one lock
//  (``BackgroundCountryDownloader``), and a suite holds the rules without a
//  session.
//

import Foundation

nonisolated struct OfflineCountryTransfers: Sendable {
    /// What a task's end says to the model.
    enum Ending: Equatable, Sendable {
        /// It is not its file's transfer, and says nothing.
        case refused
        /// Its file landed, which the landing said already.
        case landed
        /// It stopped short.
        case stopped
    }

    /// What this launch knows of one file's transfer.
    private struct FileTransfer {
        /// The task this launch last started for it.
        var owner: Int?
        var lastProgress: ContinuousClock.Instant?
        /// Whether its transfer landed and has yet to end.
        var hasLanded = false
    }

    private var files: [OfflineCountryDownloadKey: FileTransfer] = [:]
    /// The areas a cancel ended in this launch.
    private var cancelled: Set<String> = []
    /// The files a cancel ended on their own, their areas' others left
    /// running.
    private var cancelledFiles: Set<OfflineCountryDownloadKey> = []

    /// Whether `transfer`'s callbacks are its file's.
    func takes(_ transfer: OfflineCountryTransfer) -> Bool {
        if let owner = files[transfer.key]?.owner { return owner == transfer.task }
        return !cancelled.contains(transfer.key.country) && !cancelledFiles.contains(transfer.key)
    }

    /// `transfer` is starting, and whichever task its file had before is no
    /// longer taken.
    mutating func start(_ transfer: OfflineCountryTransfer) {
        files[transfer.key] = FileTransfer(owner: transfer.task)
        cancelledFiles.remove(transfer.key)
    }

    /// The area `country` was cancelled: no task of it is taken, an earlier
    /// launch's included, until one is started for a file of it again.
    mutating func cancel(country: String) {
        cancelled.insert(country)
        files = files.filter { $0.key.country != country }
    }

    /// The one file `key` names was cancelled, and its area's others were
    /// not: no task of that file is taken, an earlier launch's included,
    /// until one is started for it again.
    mutating func cancel(_ key: OfflineCountryDownloadKey) {
        cancelledFiles.insert(key)
        files[key] = nil
    }

    /// Whether progress `transfer` reports `now` is passed on: it is its
    /// file's, and the last was passed on at least `interval` ago.
    mutating func reports(
        _ transfer: OfflineCountryTransfer,
        at now: ContinuousClock.Instant,
        every interval: Duration
    ) -> Bool {
        guard takes(transfer) else { return false }
        if let last = files[transfer.key]?.lastProgress, now - last < interval { return false }
        files[transfer.key, default: FileTransfer()].lastProgress = now
        return true
    }

    /// Stages `transfer`'s file through `move`, and answers whether it did:
    /// nothing is moved for a task that is not its file's.
    mutating func land(_ transfer: OfflineCountryTransfer, by move: () throws -> Void) rethrows -> Bool {
        guard takes(transfer) else { return false }
        try move()
        files[transfer.key, default: FileTransfer()].hasLanded = true
        return true
    }

    /// `transfer` ended. Its file keeps it as its owner, so a task it
    /// replaced is still refused after it.
    mutating func end(_ transfer: OfflineCountryTransfer) -> Ending {
        guard takes(transfer) else { return .refused }
        let ended = files[transfer.key]
        files[transfer.key] = FileTransfer(owner: ended?.owner)
        return ended?.hasLanded == true ? .landed : .stopped
    }
}
