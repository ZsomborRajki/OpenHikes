//
//  HikeListOrder.swift
//  OpenHikes
//
//  What order the library is in, and what a drag does to it.
//
//  - A library is in one of ``HikeListSort``'s orders until the hiker drags a
//    row, and in *their* order from then on. The first drag writes a position
//    for every hike, because a list where only some rows have a place has no
//    answer for where the others go.
//  - Picking a sort gives the hiker's own order up. The two cannot both be in
//    force, or a hiker choosing *Longest* would get their own order back.
//  - A hike added after that first drag has no position, and goes on top: it is
//    the newest thing the hiker has.
//  - A hike being recorded or walked is pinned above the list whatever its
//    position says. The pin is applied on every arrangement and never written
//    down, so a crash mid-walk cannot leave it behind.
//

import Foundation
import OpenHikesData
import SwiftData
import SwiftUI // `move(fromOffsets:toOffset:)` uses the indices a drag reports.

enum HikeListOrder {
    /// The order to draw: the hike in progress first, then the rest. Two hikes
    /// that share a position go by date, so they do not swap places between
    /// redraws. `positions` is ``positions(of:)``'s answer.
    static func arrange(
        _ hikes: [Hike],
        activeHikeID: UUID?,
        sort: HikeListSort,
        positions: [UUID: Int]
    ) -> [Hike] {
        let rest: [Hike]
        let active = activeHikeID.flatMap { id in hikes.first { $0.id == id } }
        let unpinned = active == nil ? hikes : hikes.filter { $0.id != activeHikeID }

        if !positions.isEmpty {
            // A hike with no position is newer than the ordering itself.
            let placed = unpinned.map { (position: positions[$0.id] ?? Int.min, date: $0.date, hike: $0) }
            let ordered = placed.sorted { first, second in
                if first.position != second.position { return first.position < second.position }
                return first.date > second.date
            }
            rest = ordered.map(\.hike)
        } else {
            // Measured once each, then sorted: ``HikeListSort`` says what the
            // other way round costs.
            let relief = sort == .hilliest ? relief(of: unpinned) : [:]
            let locale = Locale.current
            let keyed = unpinned.map { hike in
                (key: sort.key(for: hike, verticalMeters: relief[hike.id], locale: locale), hike: hike)
            }
            rest = keyed.sorted { sort.precedes($0.key, $1.key, locale: locale) }.map(\.hike)
        }
        return active.map { [$0] + rest } ?? rest
    }

    /// Where each hike the hiker has placed sits: empty while a sort is in
    /// force, which a flag beside them could disagree with. A fetch, so read
    /// it once a pass and hand it on.
    static func positions(of hikes: [Hike]) -> [UUID: Int] {
        sidecars(of: hikes, matching: #Predicate { $0.listOrder != nil }).compactMapValues(\.listOrder)
    }

    private static func relief(of hikes: [Hike]) -> [UUID: Double] {
        sidecars(
            of: hikes,
            matching: #Predicate { $0.climbMeters != nil && $0.descentMeters != nil }
        ).compactMapValues(\.verticalMeters)
    }

    /// The device-local rows of `hikes` that match `predicate`, in one fetch.
    ///
    /// Not a read per hike: a hike remembers the sidecar it found but not that
    /// it found none, so one with no sidecar would be fetched again on every
    /// pass of the list's body.
    private static func sidecars(
        of hikes: [Hike],
        matching predicate: Predicate<HikeLocalState>
    ) -> [UUID: HikeLocalState] {
        guard let context = hikes.lazy.compactMap(\.modelContext).first,
              let rows = try? context.fetch(FetchDescriptor(predicate: predicate)),
              !rows.isEmpty else { return [:] }
        let shown = Set(hikes.map(\.id))
        var byHike: [UUID: HikeLocalState] = [:]
        for row in rows where shown.contains(row.hikeID) && byHike[row.hikeID] == nil {
            byHike[row.hikeID] = row
        }
        return byHike
    }

    /// Applies a drag to `displayed`, the arrangement that was on screen: the
    /// indices are `ForEach`'s, and mean nothing against any other.
    ///
    /// A hike pinned on top of it is numbered where `unpinned`, the arrangement
    /// without the pin, has it: behind the nearest hike before it that was not
    /// itself dragged.
    ///
    /// Returns the arrangement it wrote down. The positions live in the
    /// unmirrored store, which no `@Query` here observes.
    @discardableResult static func move(
        _ displayed: [Hike],
        from offsets: IndexSet,
        to destination: Int,
        pinning activeHikeID: UUID? = nil,
        over unpinned: [Hike] = []
    ) -> [Hike] {
        var moved = displayed
        moved.move(fromOffsets: offsets, toOffset: destination)
        if let pinned = moved.firstIndex(where: { $0.id == activeHikeID }),
           let place = unpinned.firstIndex(where: { $0.id == activeHikeID }) {
            let active = moved.remove(at: pinned)
            let dragged = Set(offsets.map { displayed[$0].id })
            let before = unpinned[..<place].last { !dragged.contains($0.id) }
            let index = moved.firstIndex { $0.id == before?.id }.map { $0 + 1 } ?? 0
            moved.insert(active, at: index)
        }
        renumber(moved)
        return moved
    }

    /// Gives the hiker's order up. Off every row that has a position, and not
    /// by the hikes on the list: one that iCloud took away for a while would
    /// bring its position back, and the hiker's order with it.
    static func reset(in context: ModelContext) throws {
        let placed = FetchDescriptor<HikeLocalState>(predicate: #Predicate { $0.listOrder != nil })
        for row in try context.fetch(placed) { row.listOrder = nil }
    }

    /// Writes 0, 1, 2… down every row, moved or not: gaps would make a second
    /// drag ambiguous.
    private static func renumber(_ hikes: [Hike]) {
        for (index, hike) in hikes.enumerated() where hike.listOrder != index {
            hike.listOrder = index
        }
    }
}
