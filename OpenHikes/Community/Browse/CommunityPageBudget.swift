//
//  CommunityPageBudget.swift
//  OpenHikes
//
//  How much of a query's answer one browse request may collect, once blocked
//  authors are taken out of it.
//
//  Blocked rows are taken out *before* the limit is spent. Afterwards, a page
//  that was all one blocked author's would come back empty, and so would every
//  request for it again: blocking one person would have emptied the map.
//
//  ``maxRequests`` bounds what that may cost the public database's quota, which
//  every hiker shares. Past it, the answer is whatever was collected.
//
//  Generic, because the photographs contributed to one trail need the same
//  rule. See
//  ``CloudKitCommunityTransport/contributedPhotos(for:excluding:downloadingInto:)``.
//

import Foundation
import OpenHikesData

/// A row a block can be applied to after it has arrived.
nonisolated protocol CommunityBlockableRow {
    /// Who may be blocked over this row, or `nil` for a curated route, which
    /// has nobody. See ``CommunityOrigin/blockableAuthorID``.
    var blockableAuthorID: String? { get }
}

nonisolated extension CommunityBlockableRow {
    /// Whether a block hides this row. One with no author is never hidden. The
    /// budget, the block list and the seeded transport all ask here.
    ///
    /// - Parameter isBlocked: Whether an author is blocked, asked only of a row
    ///   that has one.
    func isHidden(by isBlocked: (String) -> Bool) -> Bool {
        blockableAuthorID.map(isBlocked) ?? false
    }

    /// Whether a block on any of `blocked` hides this row, by the same rule.
    func isHidden(by blocked: Set<String>) -> Bool {
        isHidden(by: blocked.contains)
    }
}

/// Collects pages of a query until there are enough rows a hiker is allowed
/// to see, or until the request budget runs out.
nonisolated struct CommunityPageBudget<Row: CommunityBlockableRow> {
    /// How many round trips one browse request may spend. Computed, because a
    /// generic type may hold no stored static.
    static var maxRequests: Int { 4 }

    /// How many rows the caller asked for.
    let limit: Int
    /// The authors whose rows do not count towards it.
    let excluded: Set<String>

    private(set) var kept: [Row] = []
    /// Pages actually fetched. Read by tests: nothing else shows the difference
    /// between one round trip and four.
    private(set) var requestsMade = 0

    init(limit: Int, excluding excluded: Set<String>) {
        self.limit = limit
        self.excluded = excluded
    }

    /// Takes one page and says whether another is worth asking for.
    ///
    /// - Parameter hasMore: Whether the server offered a cursor.
    /// - Returns: `true` when the caller should fetch the next page.
    mutating func accept(_ page: [Row], hasMore: Bool) -> Bool {
        requestsMade += 1
        kept += excluded.isEmpty ? page : page.filter { !$0.isHidden(by: excluded) }
        return hasMore && kept.count < limit && requestsMade < Self.maxRequests
    }

    /// What the caller returns: never more than it asked for.
    var results: [Row] {
        kept.count <= limit ? kept : Array(kept.prefix(limit))
    }
}
