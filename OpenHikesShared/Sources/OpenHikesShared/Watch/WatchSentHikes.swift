//
//  WatchSentHikes.swift
//  OpenHikesShared
//
//  The hikes the hiker sent to the watch from the phone's hike screen, which
//  the watch lists and keeps whatever their age (#1992).
//
//  ## Why there is a second list
//
//  The library crosses as the newest ``WatchLibraryDigest/hikeBudget`` hikes,
//  which keeps the watch's list one a finger can scroll. A hike from last
//  season is past that, and the wrist has no way to reach it. So the phone
//  sends one across when the hiker asks: its trail, as a package the watch
//  keeps on its own disk so that it can be followed with the phone out of
//  range, and its row, on the library beside the newest ones.
//
//  ## One authority, and how long a hike stays
//
//  The phone's, and this is it. The library carries the list to the watch
//  whole every time it goes, and the watch keeps a sent trail for exactly as
//  long as the library lists it (``WatchSentTrailShelf``). A hike leaves when
//  the hiker removes it from its screen, when ``budget`` later sends push it
//  out, or when it is deleted, at the next reading of the library. So the
//  watch never keeps a trail the phone no longer has, nor more than
//  ``budget`` of them.
//
//  ## Why an entry keeps its row
//
//  The library's rows are read from the catalogue, which is swept at launch
//  and at a few moments since, not on every save. A hike recorded this
//  session is not in it yet, and a list of identifiers could not tell that
//  hike from one that was deleted. So each entry keeps the row it was sent
//  with and when: a catalogue that holds the hike names it as it is now, one
//  read after the send that does not hold it says it is gone, and one read
//  before the send says nothing about it, so the row sent stands.
//
//  The list itself is never pruned by a catalogue, only read through one. A
//  launch on the in-memory store holds no hikes, and pruning there would
//  forget every send for good; read through, a deleted hike only holds a
//  place until later sends push it out.
//
//  Kept on the phone in `UserDefaults`, and never synced: a watch is paired
//  with one phone.
//

import Foundation

/// The hikes sent to the watch, most recently sent first.
public struct WatchSentHikes: Codable, Equatable, Sendable {
    /// How many are kept. Room for the stages of a week's trip, and few
    /// enough that the watch's list still reaches the newest hikes below
    /// them, and that the trails it keeps for them stay a megabyte or so —
    /// see ``WatchTrailPackage``'s header for what one weighs.
    public static let budget = 10

    /// One send: the hike as it was when it went, and when that was.
    public struct Entry: Codable, Equatable, Sendable {
        public let hike: SharedHikeSummary
        public let sentAt: Date

        public init(hike: SharedHikeSummary, sentAt: Date) {
            self.hike = hike
            self.sentAt = sentAt
        }
    }

    /// Most recently sent first, at most ``budget``.
    public private(set) var entries: [Entry]

    public init() {
        entries = []
    }

    /// Whether `hikeID` is on the list.
    public func contains(_ hikeID: UUID) -> Bool {
        entries.contains { $0.hike.id == hikeID }
    }

    /// Puts `hike` first, taking out an earlier send of it, and lets the send
    /// longest ago go past ``budget``.
    public mutating func send(_ hike: SharedHikeSummary, at date: Date) {
        entries.removeAll { $0.hike.id == hike.id }
        entries.insert(Entry(hike: hike, sentAt: date), at: 0)
        if entries.count > Self.budget { entries.removeLast(entries.count - Self.budget) }
    }

    /// Takes `hikeID` off, and answers whether it was on.
    @discardableResult public mutating func remove(_ hikeID: UUID) -> Bool {
        let before = entries.count
        entries.removeAll { $0.hike.id == hikeID }
        return entries.count != before
    }

    /// The rows the library carries, in the list's order: each hike as
    /// `catalog` names it now, the row it was sent with where `catalog` was
    /// read before the send, and none for a hike that a catalogue read after
    /// the send no longer holds — see this file's header.
    public func rows(in catalog: SharedHikeCatalog) -> [SharedHikeSummary] {
        let current = Dictionary(catalog.hikes.map { ($0.id, $0) }) { first, _ in first }
        return entries.compactMap { entry in
            if let row = current[entry.hike.id] { return row }
            return catalog.writtenAt > entry.sentAt ? nil : entry.hike
        }
    }
}
