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
//  A send owes the watch its trail until the session has taken it
//  (``Entry/owesTrail``). Reading the trail can wait on a graph download, and
//  until `transferUserInfo` has it, this list is all that remembers it. A
//  launch sends again what an earlier one owed. A trail handed over can still
//  miss the watch, which then asks (``WatchSentTrailRequest``).
//
//  Kept in `UserDefaults` and never synced: a watch is paired with one phone.
//

import Foundation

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
        /// Whether this send's trail has yet to be handed to Watch
        /// Connectivity.
        public internal(set) var owesTrail: Bool
        /// When the session last took a trail of this hike, by the phone's
        /// clock.
        public internal(set) var handedOverAt: Date?

        public init(hike: SharedHikeSummary, sentAt: Date, owesTrail: Bool = true, handedOverAt: Date? = nil) {
            self.hike = hike
            self.sentAt = sentAt
            self.owesTrail = owesTrail
            self.handedOverAt = handedOverAt
        }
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

    /// Notes that the session took `hikeID`'s trail, as read at `readAt`, and
    /// answers whether the hike is on the list. A read made before the hike's
    /// latest send leaves that one owed: its own read is still on its way.
    @discardableResult public mutating func handedOver(_ hikeID: UUID, readAt: Date, at date: Date) -> Bool {
        guard let index = entries.firstIndex(where: { $0.hike.id == hikeID }) else { return false }
        entries[index].handedOverAt = date
        if readAt >= entries[index].sentAt { entries[index].owesTrail = false }
        return true
    }

    /// Owes the watch `hikeID`'s trail again, and answers whether that changed
    /// the list.
    @discardableResult public mutating func owe(_ hikeID: UUID) -> Bool {
        guard let index = entries.firstIndex(where: { $0.hike.id == hikeID }),
              !entries[index].owesTrail
        else { return false }
        entries[index].owesTrail = true
        return true
    }

    /// Owes `hikeID`'s trail no more, because the store no longer holds the
    /// hike. Its row stays until a later library drops it. Answers whether that
    /// changed the list.
    @discardableResult public mutating func dropDebt(_ hikeID: UUID) -> Bool {
        guard let index = entries.firstIndex(where: { $0.hike.id == hikeID }),
              entries[index].owesTrail
        else { return false }
        entries[index].owesTrail = false
        return true
    }

    /// Whether to send `hikeID`'s trail again to a watch that keeps no copy of
    /// it, and said so under the library written at `librarySentAt`.
    ///
    /// Never while a copy is on its way (`onItsWay`): being read, or in the
    /// session's queue. Nor for one handed over since that library was written,
    /// which has landed after the watch asked.
    public func answersRequest(for hikeID: UUID, askedUnder librarySentAt: Date, onItsWay: Bool) -> Bool {
        guard !onItsWay, let entry = entries.first(where: { $0.hike.id == hikeID }) else { return false }
        return entry.owesTrail || (entry.handedOverAt ?? .distantPast) < librarySentAt
    }

    /// The hikes whose trail is still owed and that were sent before `date`, in
    /// the order they were sent. For a launch that began at `date`: what it
    /// sent itself is being read already.
    public func trailsOwed(sentBefore date: Date) -> [UUID] {
        entries.reversed().filter { $0.owesTrail && $0.sentAt < date }.map(\.hike.id)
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
