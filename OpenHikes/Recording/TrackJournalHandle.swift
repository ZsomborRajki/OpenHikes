//
//  TrackJournalHandle.swift
//  OpenHikes
//
//  The calls `TrackJournal` makes on its open file. A seam for the suites: a
//  short write, or a `synchronize()` that fails after the bytes went out, are
//  the two failures the journal has to roll back from, and no real disk gives
//  either on demand.

import Foundation

nonisolated protocol TrackJournalHandle: AnyObject, Sendable {
    @discardableResult func seekToEnd() throws -> UInt64
    func write(contentsOf data: Data) throws
    func synchronize() throws
    /// Cuts the file to `offset` and leaves the file pointer there, so the
    /// next write lands at the cut.
    func truncate(atOffset offset: UInt64) throws
    func close() throws
}

nonisolated extension FileHandle: TrackJournalHandle {}
