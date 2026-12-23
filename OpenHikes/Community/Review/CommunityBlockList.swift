//
//  CommunityBlockList.swift
//  OpenHikes
//
//  The people this device does not want to see hikes from: Guideline 1.2's
//  other half beside ``CommunityReport``. A block hides somebody for the hiker
//  who blocked them and takes nothing down.
//
//  **Kept on the device, with no record type**, because the public database
//  accepts a write only from a signed-in account and browsing needs none. It is
//  not synced either (``SettingsKey/communityBlockedAuthors``).
//
//  **Keyed on the creator CloudKit stamps**
//  (``CommunityListing/blockableAuthorID``) and never on
//  ``CommunityListing/authorName``, which anybody may type and change each
//  time. The name is kept only as a label for the Settings row, and nothing
//  matches on it.
//

import Foundation
import Observation
import OrderedCollections
import os

/// The blocked authors, and the one place a block is made or undone.
@MainActor
@Observable
final class CommunityBlockList {
    /// Non-isolated so releasing the last reference never requires proving we
    /// are on the main actor (see ``LocationManager``'s deinit).
    nonisolated deinit { /* intentionally empty */ }

    /// One blocked author, as the device remembers them.
    nonisolated struct BlockedAuthor: Codable, Hashable, Identifiable, Sendable {
        /// The creator CloudKit stamped on the submission, and the only field
        /// anything matches on.
        var id: String
        /// The name the hike was published under when it was blocked, so that
        /// the entry can be recognized. Empty when there was none.
        var name: String
        /// Puts the entry a hiker just made at the top.
        var blockedAt: Date
    }

    @ObservationIgnored private static let logger = Logger(
        subsystem: "OpenHikes",
        category: "Community"
    )

    /// One observed store for the Settings rows and the browser's filter, so
    /// that a change reaches both.
    private var authorsByID: OrderedDictionary<String, BlockedAuthor> = [:]

    /// The blocked authors, newest first. What the Settings section draws.
    var authors: [BlockedAuthor] { authorsByID.values.elements }

    /// A snapshot for transport requests.
    var blockedIDs: Set<String> { Set(authorsByID.keys) }

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        authorsByID = OrderedDictionary(
            Self.load(from: defaults).map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
    }

    var isEmpty: Bool { authorsByID.isEmpty }

    // MARK: - Asking

    /// Whether this hike is from an author the hiker has blocked. Always
    /// `false` for a curated route, which nobody published.
    func isBlocked(_ listing: CommunityListing) -> Bool {
        listing.isHidden(by: authorsByID.keys.contains)
    }

    /// `listings` without anything from a blocked author.
    func excludingBlocked(_ listings: [CommunityListing]) -> [CommunityListing] {
        guard !authorsByID.isEmpty else { return listings }
        return listings.filter { !$0.isHidden(by: authorsByID.keys.contains) }
    }

    // MARK: - Changing

    /// Blocks whoever published `listing`, or does nothing if they already are.
    func block(_ listing: CommunityListing, at date: Date = .now) {
        // ``CommunityListing/init(record:)`` refuses a record without an
        // author, and ``CommunityHikeView`` offers no block on a curated route.
        // Checked anyway, because an empty id here would block every *other*
        // listing that has none.
        guard let authorID = listing.blockableAuthorID, !authorID.isEmpty else {
            Self.logger.error(
                "Refused to block listing \(listing.id, privacy: .public): it names no author."
            )
            return
        }
        block(authorID, name: listing.authorName, at: date)
    }

    /// Hides one person by the identity CloudKit stamped on their upload. A
    /// contributed photograph calls this directly, because its contributor did
    /// not publish the hike.
    ///
    /// - Parameter name: What the hiker will recognize them by in Settings,
    ///   which may be empty.
    func block(_ authorID: String, name: String?, at date: Date = .now) {
        guard !authorID.isEmpty else {
            Self.logger.error("Refused to block an empty author id.")
            return
        }
        guard !authorsByID.keys.contains(authorID) else { return }
        authorsByID.updateValue(
            BlockedAuthor(id: authorID, name: name ?? "", blockedAt: date),
            forKey: authorID,
            insertingAt: 0
        )
        save()
    }

    func unblock(_ id: String) {
        guard authorsByID.keys.contains(id) else { return }
        authorsByID.removeValue(forKey: id)
        save()
    }

    func unblockAll() {
        guard !authorsByID.isEmpty else { return }
        authorsByID.removeAll()
        save()
    }

    // MARK: - Storage

    /// JSON under one key, because an entry has three fields and the order
    /// matters.
    private func save() {
        do {
            defaults.set(try JSONEncoder().encode(authors), forKey: SettingsKey.communityBlockedAuthors)
        } catch {
            // The block holds for this launch and is lost on the next. Undoing
            // it to match the failed write would be worse.
            Self.logger.error(
                "Could not store the blocked authors: \(error.localizedDescription, privacy: .public)"
            )
        }
    }

    private static func load(from defaults: UserDefaults) -> [BlockedAuthor] {
        guard let data = defaults.data(forKey: SettingsKey.communityBlockedAuthors) else { return [] }
        do {
            return try JSONDecoder().decode([BlockedAuthor].self, from: data)
        } catch {
            // Read as "nobody is blocked", which shows a hiker what they asked
            // not to see, so it is logged. Not erased: the next launch tries
            // again.
            logger.error(
                "Could not read the blocked authors: \(error.localizedDescription, privacy: .public)"
            )
            return []
        }
    }
}
