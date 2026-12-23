//
//  WatchLibraryPublication.swift
//  OpenHikes
//
//  The library as the watch has been sent it, and what still has to go.
//
//  It rides on the session's application context, which can be refused: before
//  activation, during a switch to another watch, or by
//  `updateApplicationContext` throwing. It counts as sent only once the session
//  has taken it, or a refused context would leave the phone believing the watch
//  had switches it never got.
//
//  A launch on the in-memory fallback sends nothing. Its library would list no
//  hikes and nothing sent, and the watch would let go of every trail kept for
//  it.
//

import Foundation
import OpenHikesShared

struct WatchLibraryPublication {
    /// The phone's switches that the watch follows.
    struct Switches: Equatable {
        let autoPause: Bool
        let junctionWarnings: Bool
    }

    /// False for a launch on the in-memory fallback, which offers nothing.
    let storageIsDurable: Bool
    /// The library last handed over, sent again when only a switch changed.
    private(set) var latest: SharedHikeCatalog?
    /// Whether ``latest`` still has to reach the watch.
    private(set) var isPending = false
    /// The switches as the last context the session took carried them.
    private(set) var sentSwitches: Switches?

    init(storageIsDurable: Bool = true) {
        self.storageIsDurable = storageIsDurable
    }

    mutating func offer(_ catalog: SharedHikeCatalog) {
        guard storageIsDurable else { return }
        latest = catalog
        isPending = true
    }

    /// Makes the library pending again when a switch in `defaults` is not what
    /// the watch was last sent, and says whether anything is pending. The
    /// suite's notification names no key, so this is asked on every one.
    mutating func switchesMayHaveChanged(defaults: UserDefaults) -> Bool {
        if let sentSwitches, sentSwitches != Switches(defaults) { isPending = true }
        return isPending
    }

    /// Makes the library pending again because the hikes sent to the watch
    /// changed, which the next write reads as they stand.
    mutating func sentHikesChanged() {
        if latest != nil { isPending = true }
    }

    /// Writes the pending library through `write`, with the switches as
    /// `defaults` holds them now. A throw leaves it pending.
    mutating func flush(
        defaults: UserDefaults,
        write: (WatchLibraryDigest) throws -> Void
    ) throws {
        guard isPending, let latest else { return }
        let digest = WatchSessionCoordinator.digest(of: latest, defaults: defaults)
        try write(digest)
        isPending = false
        sentSwitches = Switches(digest)
    }
}

extension WatchLibraryPublication.Switches {
    init(_ defaults: UserDefaults) {
        self.init(
            autoPause: defaults.isOn(.autoPause),
            junctionWarnings: defaults.isOn(.junctionWarnings)
        )
    }

    /// The switches as the watch reads them off `digest`.
    init(_ digest: WatchLibraryDigest) {
        self.init(autoPause: digest.isAutoPauseOn, junctionWarnings: digest.isJunctionWarningsOn)
    }
}
