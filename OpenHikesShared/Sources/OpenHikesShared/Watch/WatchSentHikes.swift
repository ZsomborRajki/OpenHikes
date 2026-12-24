//
//  WatchSentHikes.swift
//  OpenHikesShared
//
//  The hikes the hiker sent to the watch from the phone's hike screen, which
//  the watch lists and keeps whatever their age. This list is the one
//  authority: the library carries it whole, and the watch keeps a sent trail
//  for exactly as long as the library lists it (``WatchSentTrailShelf``).
//
//  Each entry keeps the row it was sent with, and when. The catalog the library
//  is read from is swept at launch and at a few moments since, so a hike
//  recorded this session is not in it yet. One read after the send that lacks
//  the hike says it is gone; one read before says nothing. The list is never
//  pruned by a catalog, because a launch on the in-memory store holds no hikes
//  and would forget every send.
//
//  A send owes the watch its trail until the session has taken a copy read
//  since (``Entry/owesTrail``). Reading the trail can wait on a graph download,
//  and until `transferUserInfo` has it, this list is all that remembers it. A
//  launch sends again what is still owed. A trail the session took can still
//  miss the watch, which then asks (``WatchSentTrailRequest``).
//
//  Kept in `UserDefaults` and never synced: a watch is paired with one phone.
//

import Foundation

/// One copy of a sent trail: the hike's, as read at ``readAt``.
public struct WatchSentTrailStamp: Equatable, Sendable {
    public let hikeID: UUID
    /// As ``WatchLink`` carries it beside the copy's bytes, in seconds since
    /// 1970, which can lose a `Date` its last bit: the stamp the session gives
    /// back has to equal the one the list keeps.
    public let readAt: Date

    public init(hikeID: UUID, readAt: Date) {
        self.hikeID = hikeID
        self.readAt = Date(timeIntervalSince1970: readAt.timeIntervalSince1970)
    }
}

/// The hikes sent to the watch, most recently sent first.
public struct WatchSentHikes: Codable, Equatable, Sendable {
    /// How many are kept: room for a week's stages, few enough that the watch's
    /// list still reaches the newest hikes below them and that their trails
    /// stay about a megabyte.
    public static let budget = 10

    /// One send: the hike as it was when it went.
    public struct Entry: Codable, Equatable, Sendable {
        public let hike: SharedHikeSummary
        public let sentAt: Date
        /// When the copy the session took was read, or `nil` for none: none
        /// yet, one that failed, or the watch has asked for another.
        public internal(set) var takenReadAt: Date?

        /// Whether the session has yet to take a copy read since the send.
        public var owesTrail: Bool { takenReadAt.map { $0 < sentAt } ?? true }
    }

    public private(set) var entries: [Entry]

    public init() {
        entries = []
    }

    public func contains(_ hikeID: UUID) -> Bool {
        entries.contains { $0.hike.id == hikeID }
    }

    /// Puts `hike` first, and lets the send longest ago go past ``budget``.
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

    /// The session took `copy`. An earlier read that finishes after a later one
    /// leaves the trail owed: the phone may have switched watches in between.
    public mutating func sessionTook(_ copy: WatchSentTrailStamp) {
        guard let index = entries.firstIndex(where: { $0.hike.id == copy.hikeID }) else { return }
        entries[index].takenReadAt = copy.readAt
    }

    /// The session gave up on `copy`, whose trail is owed again if it is the
    /// one last taken. One the phone cancelled is reported too and never is: a
    /// later read replaced it, or its hike was taken off or sent anew.
    public mutating func sessionLost(_ copy: WatchSentTrailStamp) {
        guard let index = entries.firstIndex(where: { $0.hike.id == copy.hikeID }),
              entries[index].takenReadAt == copy.readAt
        else { return }
        entries[index].takenReadAt = nil
    }

    /// Owes the watch `hikeID`'s trail again.
    public mutating func owe(_ hikeID: UUID) {
        guard let index = entries.firstIndex(where: { $0.hike.id == hikeID }) else { return }
        entries[index].takenReadAt = nil
    }

    /// Whether to send `hikeID`'s trail again to a watch that keeps no copy of
    /// it, and said so under the library written at `librarySentAt`.
    ///
    /// Never while a copy is on its way (`onItsWay`): being read, or in the
    /// session's queue. Nor for one read since that library was written, which
    /// has landed after the watch asked. A read later than `now` is from before
    /// the phone's clock was set back, and tells nothing.
    public func answersRequest(
        for hikeID: UUID,
        askedUnder librarySentAt: Date,
        at now: Date,
        onItsWay: Bool
    ) -> Bool {
        guard !onItsWay, let entry = entries.first(where: { $0.hike.id == hikeID }) else { return false }
        guard !entry.owesTrail, let readAt = entry.takenReadAt else { return true }
        return readAt <= librarySentAt || readAt > now
    }

    /// The hikes whose trail is still owed, in the order they were sent.
    public var trailsOwed: [UUID] {
        entries.reversed().filter(\.owesTrail).map(\.hike.id)
    }

    /// The rows the library carries, in the list's order: each hike as
    /// `catalog` names it now, or as it was sent where `catalog` is older than
    /// the send.
    public func rows(in catalog: SharedHikeCatalog) -> [SharedHikeSummary] {
        let current = Dictionary(catalog.hikes.map { ($0.id, $0) }) { first, _ in first }
        return entries.compactMap { entry in
            if let row = current[entry.hike.id] { return row }
            return catalog.writtenAt > entry.sentAt ? nil : entry.hike
        }
    }
}
