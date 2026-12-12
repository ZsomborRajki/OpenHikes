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
//  ## A send owes the watch its trail until the session has taken it
//
//  The row is written at once, and the trail follows when it has been read
//  and packaged, which can wait on a trail graph being downloaded for its
//  junctions. Once `transferUserInfo` has taken it, the system queues it
//  across relaunches of either app; until then this list is the only thing
//  that remembers it. So each entry says whether its trail is still owed
//  (``Entry/owesTrail``), and a launch sends again every trail an earlier
//  launch still owed (``trailsOwed(sentBefore:)``). Without that, a phone
//  closed while it read the trail left the watch listing the hike as sent,
//  with no route kept for it.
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

    /// One send: the hike as it was when it went, when that was, and whether
    /// its trail has reached the session yet.
    public struct Entry: Codable, Equatable, Sendable {
        public let hike: SharedHikeSummary
        public let sentAt: Date
        /// Whether this send's trail has yet to be handed to Watch
        /// Connectivity. True from the send until a read made since it has
        /// been — see this file's header.
        public internal(set) var owesTrail: Bool

        public init(hike: SharedHikeSummary, sentAt: Date, owesTrail: Bool = true) {
            self.hike = hike
            self.sentAt = sentAt
            self.owesTrail = owesTrail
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

    /// Notes that the session has taken `hikeID`'s trail, as read at
    /// `readAt`, and answers whether that changed the list.
    ///
    /// A read made before the hike's latest send belongs to an earlier send,
    /// so it leaves the latest one owed: the read that send started is still
    /// on its way, and if it never arrives a later launch sends it again.
    @discardableResult public mutating func handedOver(_ hikeID: UUID, readAt: Date) -> Bool {
        guard let index = entries.firstIndex(where: { $0.hike.id == hikeID }),
              entries[index].owesTrail,
              readAt >= entries[index].sentAt
        else { return false }
        entries[index].owesTrail = false
        return true
    }

    /// The hikes whose trail is still owed and that were sent before `date`,
    /// in the order they were sent.
    ///
    /// For a launch that began at `date`: a send it made itself is being read
    /// by a task of its own, and sending that one again would only send the
    /// same trail twice. One sent before is owed by a launch that ended
    /// before the session took it.
    public func trailsOwed(sentBefore date: Date) -> [UUID] {
        entries.reversed().filter { $0.owesTrail && $0.sentAt < date }.map(\.hike.id)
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
