//
//  ShownLine.swift
//  OpenHikes
//
//  The line of the hike a screen shows, read off the main actor, and read again
//  only when it really changes. ``HikeDetailInteraction`` keeps one for every
//  screen about a hike, so a pushed one opens on the line that has landed.
//
//  Reading `hike.route` decodes the whole line on the main actor, and again
//  after every save while the hikes list is up. So no screen reads it. While
//  the hike is the selected one, its line is the read the map shares
//  (``SelectedLine``).
//
//  ``revision`` moves once for each line that lands and is not the line before
//  it: one written through the hike's own context, which moves
//  ``Hike/lineRevision``, or one another context saved, which the store watch
//  finds and ``SelectedLine/refresh()`` hands out.
//
//  The selection can move to another hike while the screen stays up: a GPX file
//  opened from Files, say. ``SelectedLine`` then answers for that one, and
//  asking it about this hike would take its read from the map. So the screen
//  reads through a pair of its own, a ``SelectedLine`` and the
//  ``SelectedLineStoreWatch`` that follows the hike for it, and goes back to
//  the shared read when the selection comes back.
//

import Foundation
import Observation
import OpenHikesData
import SwiftData

@Observable
final class ShownLine {
    /// The screen's own reader and the watch that follows the hike for it,
    /// while the selection follows another.
    private struct OwnLines {
        let lines: SelectedLine
        let watch: SelectedLineStoreWatch
        var isFollowing = false
    }

    /// Its points and the length stored beside them, from one save of the row.
    /// `nil` until the first read lands.
    private(set) var current: SelectedLine.Line?
    /// How many lines have landed since the first that were not the line before
    /// them. What a screen keys its route-derived work on.
    private(set) var revision = 0
    /// Whether the read in force failed. ``current`` is then the line from
    /// before it, or one with no points where there was none.
    private var hasFailedRead = false

    /// The read ``current`` came from, or the one it is waiting for.
    @ObservationIgnored private(set) var read: SelectedLine.Read?
    /// The read whose line has landed, by its own landing or by
    /// ``land(_:from:)``, so it lands once. Observed, because a body that found
    /// no ``lineToHandOn`` hears of the same line, read again, from nothing else.
    private var landedRead: SelectedLine.Read?
    /// For the suites.
    @ObservationIgnored private(set) var landing: Task<Void, Never>?
    @ObservationIgnored private weak var hike: Hike?
    @ObservationIgnored private var selection: SelectedLine?
    @ObservationIgnored private var selectionWatch: SelectedLineStoreWatch?
    @ObservationIgnored private var own: OwnLines?
    /// The reader the watch on the line is armed on. An observation can be
    /// ignored but never cancelled, so arming it on every save would pile them
    /// up. Observed, so ``isOwed`` follows a change of reader, and written only
    /// for one, because every write of it is a change.
    private var watchedLines: SelectedLine?
    @ObservationIgnored private var lineWrite = SelectedLine.Write()
    @ObservationIgnored private var saveWrite = SelectedLine.Write()
    /// How the screen's own reader fetches a saved row. A seam.
    @ObservationIgnored private let fetch: @Sendable (ModelContext, PersistentIdentifier) throws -> Hike?

    init(
        fetch: @escaping @Sendable (ModelContext, PersistentIdentifier) throws -> Hike? = SelectedLine.fetchHike
    ) {
        self.fetch = fetch
    }

    var pointCount: Int { current?.route.count ?? 0 }

    /// Whether the last try to read the line failed, so that ``current`` can be
    /// older than the store's. A body asks once there is a line, or it is drawn
    /// again as the first read begins.
    var isOwed: Bool { hasFailedRead || watchedLines?.owesLine == true }

    /// ``current`` for what hands the line on, to a file, a link, a picture or
    /// the community: none while it is owed, or while the line that replaced it
    /// is on its way. An edit can have cut off where the walk began, and the line
    /// kept on screen still has it.
    var lineToHandOn: SelectedLine.Line? {
        guard let current, !isOwed, hasLanded else { return nil }
        return current
    }

    /// Whether ``current`` is the line the read in force holds, and nothing has
    /// replaced it.
    private var hasLanded: Bool {
        guard let read else { return false }
        return landedRead === read && !read.isReplaced
    }

    /// ``hasLanded``, and no look for a newer line, or for the hike's own copy of
    /// the row, has failed.
    ///
    /// For work about to act on the line, not for a body: nothing observed
    /// moves when it turns true again and the same line landed.
    var isSettled: Bool { hasLanded && !isOwed && followingWatch?.owesRow != true }

    /// Waits until ``isSettled`` answers for every save of the hike's row the
    /// store holds now.
    ///
    /// For work about to write over the line. The hike can hold a line another
    /// context saved while ``isSettled`` still says the line on screen is the
    /// hike's, and the hikes list's query can bring one in before the watch has
    /// heard of the save. So the watch is asked to look now, not only waited
    /// on, and a line still owed is asked for again.
    func settle() async {
        await askAgain()?.value
        followingWatch?.checkNow()
        while true {
            if let check = followingWatch?.check {
                await check.value
            } else if let comparison = watchedLines?.refreshing {
                await comparison.value
            } else {
                break
            }
        }
        // The look found another line, which has yet to be heard of here, or was
        // heard of just now and has yet to land.
        if read?.isReplaced == true { askAgain() }
        await landing?.value
    }

    /// ``lineToHandOn`` once there is one, or `nil` when the waiting task is
    /// cancelled first. For work that can be asked for before the line has been
    /// read, such as the share card of a walk ended from the map. A line that is
    /// owed is asked for again, once.
    func landedLine() async -> SelectedLine.Line? {
        askAgain()
        for await _ in observedValues({ [self] in lineToHandOn != nil }) {
            if let lineToHandOn { return lineToHandOn }
        }
        return nil
    }

    /// Asks whichever reader follows the hike now, which reads a line that is
    /// owed once more. The selection can have moved to another hike since the
    /// last ask.
    ///
    /// - Returns: The landing of the read that is in force from here on, or `nil`
    ///   where that is the one before it.
    @discardableResult private func askAgain() -> Task<Void, Never>? {
        guard let hike, hike.isAttached else { return nil }
        let last = read
        return follow(hike, rearming: false) === last ? nil : landing
    }

    /// The store watch behind the reader the line's watch is armed on.
    private var followingWatch: SelectedLineStoreWatch? {
        guard let watchedLines else { return nil }
        return watchedLines === selection ? selectionWatch : own?.watch
    }

    /// Shows `hike`'s line from here on and hands back the read in force. Asked
    /// again about the same hike, it changes nothing that has not changed.
    /// `watch` follows the selected hike in the store, and says whether that is
    /// this one.
    @discardableResult func show(
        _ hike: Hike,
        selection: SelectedLine,
        followedBy watch: SelectedLineStoreWatch
    ) -> SelectedLine.Read {
        if self.hike !== hike || self.selection !== selection {
            self.hike = hike
            self.selection = selection
            selectionWatch = watch
            stopOwnLines()
            if watchedLines != nil { watchedLines = nil }
            read = nil
            if landedRead != nil { landedRead = nil }
            landing = nil
            hasFailedRead = false
            if current != nil { current = nil }
            watchSaves(of: hike)
        }
        return follow(hike, rearming: false)
    }

    /// Lands `line` in the same turn as the work the screen built from it, so
    /// that both are drawn in one pass. Left to its own landing, which compares
    /// it off the main actor, the line arrives a turn later and the screen is
    /// drawn twice.
    ///
    /// - Parameter line: `nil` for a read that failed, which leaves the line on
    ///   screen where it is.
    func land(_ line: SelectedLine.Line?, from read: SelectedLine.Read) {
        guard read === self.read, landedRead !== read else { return }
        guard let line else {
            hasFailedRead = true
            if current == nil { current = .nothing }
            return
        }
        landedRead = read
        hasFailedRead = false
        current = line
    }

    /// Arms the watch on the line before reading it, so that a write after the
    /// read is heard.
    @discardableResult private func follow(_ hike: Hike, rearming: Bool) -> SelectedLine.Read {
        let lines = lines(for: hike)
        if rearming || watchedLines !== lines {
            if watchedLines !== lines { watchedLines = lines }
            lineWrite = lines.watch(hike) { [weak self] write in self?.lineDidChange(write) }
        }
        let next = lines.read(of: hike)
        if var own, !own.isFollowing, own.lines === lines {
            own.watch.follow(hike, since: lines.readBegan(for: hike) ?? .now)
            own.isFollowing = true
            self.own = own
        }
        install(next)
        return next
    }

    /// The selection's reader while its watch follows `hike`, and the screen's
    /// own otherwise.
    private func lines(for hike: Hike) -> SelectedLine {
        if let selection, selectionWatch?.follows(hike) == true {
            stopOwnLines()
            return selection
        }
        if let own { return own.lines }
        let lines = SelectedLine(fetch: fetch)
        let watch = SelectedLineStoreWatch(
            hikeIsGone: { [selectionWatch] in selectionWatch?.hikeIsGone($0) },
            lineMayHaveChanged: { lines.refresh() }
        )
        own = OwnLines(lines: lines, watch: watch)
        return lines
    }

    private func stopOwnLines() {
        own?.watch.stopFollowing()
        own = nil
    }

    /// A write to the line, or a ``SelectedLine/refresh()`` that found one in
    /// the store.
    private func lineDidChange(_ write: SelectedLine.Write) {
        guard write === lineWrite, let hike, hike.isAttached else { return }
        follow(hike, rearming: true)
    }

    /// Hears every refresh of the hike, which under the hikes list's query is
    /// every save to the store, to ask again whose reader to read through.
    /// Registers `route` without decoding it.
    private func watchSaves(of hike: Hike) {
        let write = SelectedLine.Write()
        saveWrite = write
        withObservationTracking {
            hike.trackRouteChanges()
        } onChange: { [weak self] in
            Task { @MainActor in self?.hikeWasSaved(write) }
        }
    }

    /// A hike no longer in its context is left alone: a new read would decode a
    /// line no row holds.
    private func hikeWasSaved(_ write: SelectedLine.Write) {
        guard write === saveWrite, let hike, hike.isAttached else { return }
        watchSaves(of: hike)
        follow(hike, rearming: false)
    }

    /// Makes `next` the read in force, and the line on screen once it lands,
    /// unless it failed or a newer read has replaced it by then. The same line
    /// read again leaves ``current`` as it is: a new value of it would draw every
    /// reader again for nothing.
    private func install(_ next: SelectedLine.Read) {
        guard next !== read else { return }
        let replacing = read != nil
        read = next
        let shown = current
        landing = Task { [weak self] in
            guard let line = await next.line else {
                self?.land(nil, from: next)
                return
            }
            let isNew = await Self.isNew(line, replacing: shown)
            guard let self, read === next else { return }
            if landedRead !== next {
                landedRead = next
                hasFailedRead = false
                if isNew { current = line }
            }
            if replacing, isNew { revision &+= 1 }
        }
    }

    /// Compared off the main actor: a long route is a long comparison.
    @concurrent
    nonisolated private static func isNew(
        _ line: SelectedLine.Line,
        replacing shown: SelectedLine.Line?
    ) async -> Bool {
        guard let shown else { return true }
        return line.distanceMeters != shown.distanceMeters || line.route != shown.route
    }
}
