//
//  AutoSaveTileStore.swift
//  OpenHikes
//
//  Keeps tiles for the one hike being auto-saved, as a side effect of the map
//  drawing them: no enumeration and no extra requests. It is how a map with no
//  download of its own is saved at all.
//
//  A tile a downloaded country holds is left alone: it draws with no signal
//  already, and a copy would count against the hike's cap.
//
//  A tile drawn out of memory is offered too, since no load finds it: it may
//  have been drawn before the switch went on or the hike was selected.
//

import CoreLocation
import Foundation
import os
import Synchronization

/// Bridges the background tile loads to the one hike being auto-saved. Safe to
/// call from any thread or task.
nonisolated final class AutoSaveTileStore: Sendable {
    static let shared = AutoSaveTileStore()

    private static let logger = Logger(subsystem: "OpenHikes", category: "AutoSaveTiles")

    /// Soft per-hike cap. Smaller than the bulk downloader's budget, since this
    /// accrues silently.
    static let tileCap = 3000
    /// How far past the route's bounding box a tile is still fair game to save.
    static let corridorBufferMeters: CLLocationDistance = 1500

    private struct ActiveHike {
        let id: UUID
        var corridor: TileCorridor
        var acceptsNewClaims: Bool
        /// Every key known to belong to this hike, from its manifest and this
        /// session: what dedupes and what the cap counts.
        var knownKeys: Set<String>
        /// The ones saved this session and not yet drained into the manifest.
        var pendingKeys: Set<String>
        /// Keys the draw pass has queued from memory, so that a tile
        /// ``considerPersisting(key:z:x:y:)`` turns down is not queued again on
        /// every pass. Emptied when the hike takes claims again after a
        /// suspension, which turns down whatever the worker reaches meanwhile.
        var offeredFromMemory: Set<String> = []

        /// Runs `body` on this hike where it is, through the store's optional
        /// (`state?.change { … }`). See
        /// ``AutoSaveTileStore/mutate(_:ifID:_:)``.
        mutating func change<Result>(_ body: (inout Self) -> Result) -> Result {
            body(&self)
        }
    }

    /// A tile drawn out of memory, waiting to be offered.
    private struct MemoryOffer: Sendable {
        let key: String
        let z: Int
        let x: Int
        let y: Int
    }

    /// The tiles waiting, and the one worker offering them: `nil` once the
    /// queue is empty.
    private struct MemoryOffers {
        var queue: [MemoryOffer] = []
        var worker: Task<Void, Never>?
    }

    private struct PersistenceClaim {
        let hikeID: UUID
        let isNewKey: Bool
    }

    /// What a claim on a tile would come to, asked before anything slower is.
    private enum Prospect {
        case refused
        /// The hike has it already, so a claim only re-promotes its bytes.
        case known
        /// It would be new to the hike, which is under its cap.
        case new
    }

    private let state = Mutex<ActiveHike?>(nil)
    private let memoryOffers = Mutex(MemoryOffers())

    /// Wakes whoever is waiting to hear that a tile has been claimed.
    private let pendingKeyWakeups = EventFeed<Void>()

    /// Where claimed tiles are promoted to durable storage. Injectable, so a
    /// test has its own directories and its own active hike.
    private let tileCache: TileCache

    init(tileCache: TileCache = .shared) {
        self.tileCache = tileCache
    }

    /// Installs the hike while its corridor is prepared off the main actor. The
    /// empty corridor rejects every tile, so nothing is claimed before its real
    /// bounds arrive.
    func beginActiveHike(
        id: UUID,
        knownKeys: Set<String>,
        acceptsNewClaims: Bool = true
    ) {
        state.withLock { activeLock in
            activeLock = ActiveHike(
                id: id,
                corridor: TileCorridor(route: [], bufferMeters: 0),
                acceptsNewClaims: acceptsNewClaims,
                knownKeys: knownKeys,
                pendingKeys: []
            )
        }
    }

    /// Applies a prepared corridor only if the same hike is still active.
    func updateCorridor(_ corridor: TileCorridor, for hikeID: UUID) {
        state.withLock { state in
            Self.mutate(&state, ifID: hikeID) { $0.corridor = corridor }
        }
    }

    /// Stops auto-saving.
    func clearActiveHike() {
        state.withLock { $0 = nil }
    }

    func isCapReached(for hikeID: UUID) -> Bool {
        state.withLock { state in
            guard let state, state.id == hikeID else { return false }
            return state.knownKeys.count >= Self.tileCap
        }
    }

    /// Called after a tile has been resolved for display. Moves it into durable
    /// storage, bytes unchanged, if a hike is taking claims, the tile falls in
    /// its corridor and in no downloaded country, and a key new to the hike is
    /// under its cap.
    func considerPersisting(key: String, z: Int, x: Int, y: Int) {
        assertOffMainThread("considerPersisting moves a file on disk — call it off the main thread")
        // Before the claim, so the hike is never told it has a tile a country
        // holds. Only for a tile that would be new to it, so that every other
        // costs one lock.
        switch prospect(forKey: key, z: z, x: x, y: y) {
        case .refused: return
        case .known: break
        case .new: guard !tileCache.isHeldByDownloadedCountry(key) else { return }
        }
        // Claimed first, so two threads drawing the tile don't both move it.
        // `releaseClaim` undoes that if the bytes never land.
        let claim = state.withLock { state -> PersistenceClaim? in
            // The chain's own `nil` is no hike at all, and refuses as well.
            let answer = state?.change { hike -> PersistenceClaim? in
                guard hike.acceptsNewClaims else { return nil }
                let isNewKey = !hike.knownKeys.contains(key)
                guard
                    !isNewKey || hike.knownKeys.count < Self.tileCap,
                    hike.corridor.overlaps(z: z, x: x, y: y)
                else { return nil }
                if isNewKey {
                    hike.knownKeys.insert(key)
                    hike.pendingKeys.insert(key)
                }
                return PersistenceClaim(hikeID: hike.id, isNewKey: isNewKey)
            }
            return answer.flatMap(\.self)
        }
        guard let claim else { return }

        // A claim no bytes back counts against the cap and is never
        // reconsidered, so the tile would stay missing offline. The move fails
        // when there is no cached copy.
        guard tileCache.promoteCachedTile(forKey: key) else {
            if claim.isNewKey {
                releaseClaim(on: key, by: claim.hikeID)
            }
            return
        }
        // Outside the state lock, which a reader needs to do anything about it.
        if claim.isNewKey {
            pendingKeyWakeups.send(())
        }
        #if DEBUG
        Self.logger.debug("Auto-saved tile \(key, privacy: .public)")
        #endif
    }

    /// Called by the map's draw pass for a tile it drew out of memory.
    ///
    /// The draw pass must not wait on the disk, so this asks only what the
    /// state lock answers and queues the tile. `key` is made only once the rest
    /// passes, so a map nobody is saving costs each drawn tile one lock. One
    /// worker off the draw path hands the queue to
    /// ``considerPersisting(key:z:x:y:)``.
    func offerTileDrawnFromMemory(z: Int, x: Int, y: Int, key: () -> String) {
        let offer = state.withLock { state -> MemoryOffer? in
            let mayClaim = state.map { hike in
                hike.acceptsNewClaims
                    && hike.knownKeys.count < Self.tileCap
                    && hike.corridor.overlaps(z: z, x: x, y: y)
            }
            guard mayClaim == true else { return nil }
            let tileKey = key()
            // In place: a binding of the hike would hold a second reference to
            // its sets and copy one to insert.
            guard state.map({ !$0.knownKeys.contains(tileKey) }) == true,
                  state?.offeredFromMemory.insert(tileKey).inserted == true
            else { return nil }
            return MemoryOffer(key: tileKey, z: z, x: x, y: y)
        }
        guard let offer else { return }
        memoryOffers.withLock { offers in
            offers.queue.append(offer)
            guard offers.worker == nil else { return }
            offers.worker = Task(priority: .utility) { [weak self] in
                await self?.offerQueuedTiles()
            }
        }
    }

    /// The worker behind ``offerTileDrawnFromMemory(z:x:y:key:)``. One at a
    /// time, so a screenful of tiles is a few file moves in a row and not a
    /// task each.
    @concurrent
    private func offerQueuedTiles() async {
        var batch = nextMemoryOffers()
        while !batch.isEmpty {
            for offer in batch {
                considerPersisting(key: offer.key, z: offer.z, x: offer.x, y: offer.y)
            }
            batch = nextMemoryOffers()
        }
    }

    /// What is queued. Empty, with the worker gone under the same lock, once
    /// nothing is.
    private func nextMemoryOffers() -> [MemoryOffer] {
        memoryOffers.withLock { offers in
            if offers.queue.isEmpty { offers.worker = nil }
            let batch = offers.queue
            offers.queue.removeAll()
            return batch
        }
    }

    /// Test seam: waits until every tile queued from memory has been offered.
    func waitForMemoryOffers() async {
        while let worker = memoryOffers.withLock({ $0.worker }) {
            await worker.value
        }
    }

    /// Whether a tile could be claimed at all, and whether it would be new. The
    /// claim asks again under its own lock, where the answer is acted on.
    private func prospect(forKey key: String, z: Int, x: Int, y: Int) -> Prospect {
        state.withLock { state in
            guard let hike = state, hike.acceptsNewClaims, hike.corridor.overlaps(z: z, x: x, y: y) else {
                return .refused
            }
            if hike.knownKeys.contains(key) { return .known }
            return hike.knownKeys.count < Self.tileCap ? .new : .refused
        }
    }

    /// A signal each time a tile newly claimed for the active hike is durably
    /// on disk, so ``AutoSaveController`` has something to fold in.
    ///
    /// `bufferingNewest(1)`: the payload is "there is work", so a screenful of
    /// tiles collapses into one wake-up. Each call is a stream of its own, so a
    /// drain that ends leaves the next one hearing the claims after it.
    func pendingKeySignals() -> AsyncStream<Void> {
        pendingKeyWakeups.events(bufferingPolicy: .bufferingNewest(1))
    }

    /// **Test seam**: how many consumers are waiting on
    /// ``pendingKeySignals()``, the only trace a finished drain leaves.
    var pendingSignalObserverCount: Int {
        pendingKeyWakeups.readerCount
    }

    /// Gives back a claim whose tile never made it to disk. Scoped to the hike
    /// that took it, because the selection may have changed since.
    private func releaseClaim(on key: String, by hikeID: UUID) {
        state.withLock { state in
            Self.mutate(&state, ifID: hikeID) { hike in
                hike.knownKeys.remove(key)
                hike.pendingKeys.remove(key)
            }
        }
    }

    /// Returns and clears the keys saved for `hikeID` since the last drain.
    func drainPendingKeys(for hikeID: UUID) -> Set<String> {
        state.withLock { state -> Set<String> in
            Self.mutate(&state, ifID: hikeID) { hike in
                let drained = hike.pendingKeys
                hike.pendingKeys = []
                return drained
            } ?? []
        }
    }

    /// Stops new claims and returns the pending keys under one lock. They stay
    /// pending until SwiftData has saved the manifest.
    func suspendAndSnapshotPendingKeys(for hikeID: UUID) -> Set<String> {
        state.withLock { state -> Set<String> in
            Self.mutate(&state, ifID: hikeID) { hike in
                hike.acceptsNewClaims = false
                return hike.pendingKeys
            } ?? []
        }
    }

    /// Removes only the keys saved to SwiftData. Any claimed since stay
    /// pending.
    func acknowledgePendingKeys(_ keys: Set<String>, for hikeID: UUID) {
        state.withLock { state in
            Self.mutate(&state, ifID: hikeID) { $0.pendingKeys.subtract(keys) }
        }
    }

    func resumePersisting(for hikeID: UUID) {
        state.withLock { state in
            Self.mutate(&state, ifID: hikeID) { hike in
                hike.acceptsNewClaims = true
                hike.offeredFromMemory.removeAll()
            }
        }
    }

    /// Runs `body` on the active hike in place when it is `hikeID`'s, and
    /// answers `nil` otherwise. A copy written back would hold a second
    /// reference to each of its sets, so the first change to one would copy up
    /// to ``tileCap`` keys, inside the lock the draw pass takes for every tile
    /// it draws from memory.
    private static func mutate<Result>(
        _ state: inout ActiveHike?,
        ifID hikeID: UUID,
        _ body: (inout ActiveHike) -> Result
    ) -> Result? {
        guard state?.id == hikeID else { return nil }
        return state?.change(body)
    }
}
