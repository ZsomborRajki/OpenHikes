//
//  StubTileMemory.swift
//  OpenHikesTests
//
//  The `NSCache` of a cache under test, so that no suite's outcome goes by how
//  much memory the machine running it has free: a real one keeps less, or
//  nothing, while that is short.
//

import Foundation
@testable import OpenHikes
import Synchronization

// swiftlint:disable legacy_objc_type
/// Keeps every tile its limits leave room for, the oldest going first, as an
/// `NSCache` does with memory to spare. Or, where told to, none at all, as one
/// does without.
nonisolated final class StubTileMemory: TileCache.MemoryCache, @unchecked Sendable {
    private typealias Entry = (key: NSString, tile: TileCache.MemoryTile, cost: Int)

    private let lock = NSLock()
    /// Oldest first.
    private var entries: [Entry] = []
    private var isShortOfMemory: Bool

    init(isShortOfMemory: Bool = false) {
        self.isShortOfMemory = isShortOfMemory
        super.init()
    }

    /// What a shortage does to a cache that is in use: all it has goes too.
    func runShortOfMemory() {
        lock.withLock {
            isShortOfMemory = true
            entries = []
        }
    }

    override var totalCostLimit: Int {
        didSet { lock.withLock { keepToTheLimits() } }
    }

    override func object(forKey key: NSString) -> TileCache.MemoryTile? {
        lock.withLock { entries.last { $0.key == key }?.tile }
    }

    override func setObject(_ tile: TileCache.MemoryTile, forKey key: NSString, cost: Int) {
        lock.withLock {
            guard !isShortOfMemory else { return }
            entries.removeAll { $0.key == key }
            entries.append((key, tile, cost))
            keepToTheLimits()
        }
    }

    override func removeObject(forKey key: NSString) {
        lock.withLock { entries.removeAll { $0.key == key } }
    }

    override func removeAllObjects() {
        lock.withLock { entries = [] }
    }

    private func keepToTheLimits() {
        var cost = entries.reduce(0) { $0 + $1.cost }
        while cost > totalCostLimit || entries.count > countLimit { cost -= entries.removeFirst().cost }
    }
}
// swiftlint:enable legacy_objc_type

extension TileCache {
    /// What a load for the map that began now would be held in.
    nonisolated var mapRound: Int { drawnTiles.withLock { $0.round } }
}
