//
//  OfflineCountryTransfers.swift
//  OpenHikes
//
//  Which session task a country file's callbacks are taken from. Cancelling an
//  area and downloading it again asks for the same files under the same key,
//  and the cancelled task can still report, finish or end after its replacement
//  has begun or ended.
//
//  A file's owner is the task this launch last started for it, and it stays the
//  owner once it has ended, so a task it replaced is still refused. A file this
//  launch has started nothing for is an earlier launch's, whose tasks are taken
//  as they come, unless a cancel has ended its area or the file since. A
//  background session never gives a new task an identifier of an earlier
//  launch's, even one that finished while the app was away and has yet to say
//  so (watched, not documented).
//
//  A value, so the session's callbacks decide and record under one lock, and a
//  suite holds the rules without a session.
//

import Foundation

nonisolated struct OfflineCountryTransfers: Sendable {
    enum Ending: Equatable, Sendable {
        /// It is not its file's transfer, and says nothing.
        case refused
        case landed
        case stopped
    }

    private struct FileTransfer {
        /// The task this launch last started for it.
        var owner: Int?
        var lastProgress: ContinuousClock.Instant?
        var hasLanded = false
    }

    private var files: [OfflineCountryDownloadKey: FileTransfer] = [:]
    /// The areas a cancel ended in this launch.
    private var cancelled: Set<String> = []
    /// The files a cancel ended on their own.
    private var cancelledFiles: Set<OfflineCountryDownloadKey> = []

    /// Whether `transfer`'s callbacks are its file's.
    func takes(_ transfer: OfflineCountryTransfer) -> Bool {
        if let owner = files[transfer.key]?.owner { return owner == transfer.task }
        return !cancelled.contains(transfer.key.country) && !cancelledFiles.contains(transfer.key)
    }

    mutating func start(_ transfer: OfflineCountryTransfer) {
        files[transfer.key] = FileTransfer(owner: transfer.task)
        cancelledFiles.remove(transfer.key)
    }

    /// No task of the area is taken, an earlier launch's included, until one is
    /// started for a file of it again.
    mutating func cancel(country: String) {
        cancelled.insert(country)
        files = files.filter { $0.key.country != country }
    }

    /// The same, of the one file `key` names.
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

    /// Stages `transfer`'s file through `move`, and answers whether it did.
    mutating func land(_ transfer: OfflineCountryTransfer, by move: () throws -> Void) rethrows -> Bool {
        guard takes(transfer) else { return false }
        try move()
        files[transfer.key, default: FileTransfer()].hasLanded = true
        return true
    }

    /// `transfer` ended. Its file keeps it as its owner.
    mutating func end(_ transfer: OfflineCountryTransfer) -> Ending {
        guard takes(transfer) else { return .refused }
        let ended = files[transfer.key]
        files[transfer.key] = FileTransfer(owner: ended?.owner)
        return ended?.hasLanded == true ? .landed : .stopped
    }
}
