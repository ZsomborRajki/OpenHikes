//
//  CommonsPhotoArrivals.swift
//  OpenHikes
//
//  A curated route's Commons photographs while they are on their way, as the
//  preview draws them: whether it is still looking, how many placeholders the
//  strip still owes, and which photographs may join it now.
//
//  ## Still looking, then a count
//
//  The preview says it is looking until the pick is made, and draws no
//  placeholders before then, because until then the honest count is anything
//  from none to a dozen: a row of placeholders that empties itself reads as a
//  failure. Once the pick is made, the strip owes exactly that many, and a
//  thumbnail that does not arrive takes its placeholder with it the moment it
//  is known, whatever is still out ahead of it. See ``CommonsRouteProgress``.
//
//  ## In walking order, as soon as that order allows
//
//  The thumbnails download a few at a time and finish in any order, while the
//  strip and the map read in walking order and a photograph's place in the
//  gallery is its position in it. So a photograph is shown once every one
//  before it on the walk has landed or failed: one that lands early waits for
//  those, and is shown with them. The strip only ever grows at its end. It
//  never moves a tile the hiker is about to tap, never renumbers a photograph
//  whose page or pin is already open, and the map can add a pin without
//  taking the others down — see
//  ``MapView/Coordinator/applyCommunityPhotoPins(_:on:)``.
//
//  The downloads start in walking order, so the wait is for at most the ones
//  already out, and usually for none.
//

nonisolated struct CommonsPhotoArrivals: Equatable, Sendable {
    /// How many photographs were picked, or `nil` while the route is still
    /// being searched.
    private(set) var picked: Int?
    /// The first slot of the pick neither shown nor dropped yet.
    private(set) var next = 0
    /// What has landed beyond ``next``, waiting for the slots before it. A
    /// `nil` value is a thumbnail that did not arrive.
    private var early: [Int: CommonsPhoto?] = [:]

    /// Whether the route is still being searched, before anything is known
    /// about how many photographs it has.
    var isSearching: Bool { picked == nil }

    /// The slots the strip still draws placeholders for, in walking order:
    /// picked, not yet shown, and not known to have failed. Empty while the
    /// route is being searched.
    ///
    /// A thumbnail that did not arrive takes its placeholder at once, even
    /// while one ahead of it on the walk is still out, so the strip never
    /// promises a photograph that cannot come. One that landed early keeps
    /// its placeholder until it can be shown in its turn.
    var owed: [Int] {
        guard let picked else { return [] }
        return (next..<max(next, picked)).filter { slot in
            switch early[slot] {
            case .some(.none): false
            case .none, .some(.some): true
            }
        }
    }

    /// The placeholders for ``owed``, each with an identity of its own.
    ///
    /// Not the slot number itself. The strip draws the placeholders in the
    /// same lazy stack as the photographs, which are keyed by their gallery
    /// index, and a slot and an index are both small integers. On a route
    /// with no contributed photographs, or before its contributed set has
    /// landed, the photograph from slot 0 *is* gallery index 0. The stack
    /// took it for the placeholder it replaced, at the same place under the
    /// same identity, so the tile never appeared: its `.task` never decoded
    /// the picture, it stayed a placeholder for good, and a screen reader
    /// found the placeholder's symbol where the button to open the photograph
    /// should have been.
    var owedPlaceholders: [Placeholder] { owed.map(Placeholder.init) }

    /// Where one owed photograph is drawn in the strip, told apart by its
    /// type from every photograph's gallery index. See ``owedPlaceholders``.
    struct Placeholder: Hashable, Identifiable, Sendable {
        let slot: Int
        var id: Self { self }
    }

    /// Takes in one report, and answers the photographs that may join the
    /// strip now, in walking order, after every one already answered.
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
