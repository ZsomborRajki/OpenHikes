//
//  CommonsPhotoArrivals.swift
//  OpenHikes
//
//  A curated route's Commons photographs while they are on their way: whether
//  it is still looking, how many placeholders the strip owes, and which
//  photographs may join it now.
//
//  No placeholders before the pick is made: until then the count can be none,
//  and a row of placeholders that empties itself reads as a failure. After it,
//  exactly as many as were picked, less any that failed.
//
//  The thumbnails finish in any order, and the strip is in walking order. So
//  one that lands early waits for those before it, and the strip only ever
//  grows at its end: no tile moves under a finger, no open photograph is
//  renumbered, and the map adds pins without taking others down. The downloads
//  start in walking order, so the wait is short.
//

nonisolated struct CommonsPhotoArrivals: Equatable, Sendable {
    /// How many photographs were picked, or `nil` while the route is still
    /// being searched.
    private(set) var picked: Int?
    private(set) var next = 0
    /// What has landed beyond ``next``. A `nil` value is a thumbnail that did
    /// not arrive.
    private var early: [Int: CommonsPhoto?] = [:]

    /// Whether the route is still being searched.
    var isSearching: Bool { picked == nil }

    /// The slots the strip still draws placeholders for, in walking order:
    /// picked, not yet shown, and not known to have failed. One that landed
    /// early keeps its placeholder until its turn.
    var owed: [Int] {
        guard let picked else { return [] }
        return (next..<max(next, picked)).filter { slot in
            switch early[slot] {
            case .some(.none): false
            case .none, .some(.some): true
            }
        }
    }

    /// The placeholders for ``owed``, each with an identity of its own type.
    ///
    /// Never the bare slot number: the photographs in the same lazy stack are
    /// keyed by their gallery index, and slot 0 would be the photograph of
    /// index 0. The stack then keeps the placeholder in its place, and that
    /// photograph never appears.
    var owedPlaceholders: [Placeholder] { owed.map(Placeholder.init) }

    /// Where one owed photograph is drawn in the strip. See
    /// ``owedPlaceholders``.
    struct Placeholder: Hashable, Identifiable, Sendable {
        let slot: Int
        var id: Self { self }
    }

    /// Takes in one report, and answers the photographs that may join the strip
    /// now, in walking order.
    mutating func record(_ progress: CommonsRouteProgress) -> [CommonsPhoto] {
        switch progress {
        case .picked(let count):
            picked = count
            return []
        case let .landed(slot, photo):
            // A slot already shown, or already waiting, is not landed twice.
            guard slot >= next, !early.keys.contains(slot) else { return [] }
            early.updateValue(photo, forKey: slot)
            var ready: [CommonsPhoto] = []
            while let arrived = early.removeValue(forKey: next) {
                if let arrived { ready.append(arrived) }
                next += 1
            }
            return ready
        }
    }
}
