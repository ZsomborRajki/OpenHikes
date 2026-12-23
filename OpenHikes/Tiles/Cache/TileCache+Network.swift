//
//  TileCache+Network.swift
//  OpenHikes
//
//  What the cache may put on the radio, and when.
//

import Foundation
import Network
import Synchronization

nonisolated extension TileCache {

    /// Tracks network conditions and notifies renderers when interactive
    /// fetching changes from blocked to allowed.
    func startMonitoringNetwork() {
        monitor.pathUpdateHandler = { [weak self] path in
            self?.applyPath(
                TileNetworkConditions(
                    isOnline: path.status == .satisfied,
                    isExpensive: path.isExpensive,
                    isConstrained: path.isConstrained
                )
            )
        }
        monitor.start(queue: DispatchQueue(label: "TileCache.network"))
    }

    /// Records conditions, notifying renderers when interactive fetching
    /// becomes allowed. Shared by the monitor and the test seams.
    private func applyPath(_ next: TileNetworkConditions) {
        let old = conditions.withLock { previous in
            let old = previous
            previous = next
            return old
        }
        // Asked of the policy rather than compared field by field, so it cannot
        // drift from what a load will do. `.interactive` weighs no power today.
        // If it ever does, this needs a power observer too: only a path update
        // reaches here.
        let power = readPower()
        let wasAllowed = TileNetworkPolicy.decide(.interactive, conditions: old, power: power).isAllowed
        let isAllowed = TileNetworkPolicy.decide(.interactive, conditions: next, power: power).isAllowed
        if isAllowed, !wasAllowed { notifyInteractiveFetchUnblocked() }
    }

    /// Whether a fetch for `purpose` may open a connection now, and why not if
    /// not.
    func networkDecision(for purpose: TileFetchPurpose) -> TileNetworkDecision {
        TileNetworkPolicy.decide(
            purpose,
            conditions: networkConditions,
            power: readPower()
        )
    }

    #if DEBUG
    /// Test hook: the reachability changes that a cache which does not monitor
    /// the network never hears of.
    func setReachable(_ reachable: Bool) {
        applyPath(TileNetworkConditions(isOnline: reachable))
    }

    /// Test hook: the metered and constrained conditions a simulator never
    /// reports.
    func setNetworkConditions(_ next: TileNetworkConditions) {
        applyPath(next)
    }

    /// Test hook: the bounds the memory tier was really configured with.
    var memoryLimits: (count: Int, bytes: Int) {
        (memory.countLimit, memory.totalCostLimit)
    }
    #endif

    /// Registers an interactive-fetch listener, held weakly.
    func addObserver(_ observer: TileCacheObserver) {
        observers.withLock { boxes in
            boxes.removeAll { $0.value == nil }
            boxes.append(WeakObserver(value: observer))
        }
    }

    func removeObserver(_ observer: TileCacheObserver) {
        observers.withLock { boxes in
            boxes.removeAll { $0.value == nil || $0.value === observer }
        }
    }

    func notifyInteractiveFetchUnblocked() {
        // Before any listener is told, because a listener redraws, and a redraw
        // reads the memory tier first (``staleCoverageInvalidatedAt``).
        staleCoverageInvalidatedAt.withLock { $0 = Date() }
        // `setNeedsDisplay` needs the main thread, and the path handler fires
        // off it.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let live = observers.withLock { boxes -> [TileCacheObserver] in
                boxes.removeAll { $0.value == nil }
                return boxes.compactMap(\.value)
            }
            live.forEach { $0.tileCacheDidUnblockInteractiveFetches() }
        }
    }
}
