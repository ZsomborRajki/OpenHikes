//
//  WatchLibraryPublication.swift
//  OpenHikes
//
//  The library as the watch has been sent it, and what still has to go.
//
//  The library rides on the session's application context, with the
//  Auto-Pause and junction warnings switches beside it, and the hikes sent to
//  the watch (``WatchSentHikes``) with them, and a context can be
//  refused: before activation, during a switch to another watch, or by
//  `updateApplicationContext` throwing. Something is counted sent only once
//  the session has taken it. Marked sent before the write, a refused context
//  left the phone believing the watch had switches it never got, and with
//  nothing pending a later notification carrying the same switch had nothing
//  to send again.
//
//  A launch on the in-memory fallback sends nothing. Its store holds no
//  hikes, so its library would list none, and nothing sent to the watch
//  either: the watch would empty its list and let go of every trail kept for
//  it, and the next launch would list them again with nothing left to draw.
//  The watch keeps the library it has until a launch that can read one.
//
//  A value with the write handed in, so a suite can refuse one and accept
//  the next; `WatchSessionCoordinator` hands in the session's own, and tries
//  again on activation, when the watch comes to the front, and on every
//  change of a switch or of the library.
//

import Foundation
import OpenHikesShared

struct WatchLibraryPublication {
    /// The phone's switches that the watch follows, sent to it with the
    /// library.
    struct Switches: Equatable {
        let autoPause: Bool
        let junctionWarnings: Bool
    }

    /// False for a launch whose store is the in-memory fallback, which
    /// offers nothing — see this file's header.
    let storageIsDurable: Bool
    /// The library last handed over, sent again when only a switch changed.
    private(set) var latest: SharedHikeCatalog?
    /// Whether ``latest`` still has to reach the watch: it came before the
    /// session could take it, its write was refused, or a switch has moved
    /// since the last one taken.
    private(set) var isPending = false
    /// The switches as the last context the session took carried them; `nil`
    /// before the first one, which carries both whatever they are.
    private(set) var sentSwitches: Switches?

    init(storageIsDurable: Bool = true) {
        self.storageIsDurable = storageIsDurable
    }

    /// `catalog` is the library now, and waits for ``flush(defaults:write:)``,
    /// unless the launch's storage is not durable.
    mutating func offer(_ catalog: SharedHikeCatalog) {
        guard storageIsDurable else { return }
        latest = catalog
        isPending = true
    }

    /// Makes the library pending again when a switch in `defaults` is not
    /// what the watch was last sent, and says whether anything is pending.
    /// The suite's notification names no key, so this is asked on every one.
    mutating func switchesMayHaveChanged(defaults: UserDefaults) -> Bool {
        if let sentSwitches, sentSwitches != Switches(defaults) { isPending = true }
        return isPending
    }

    /// Makes the library pending again because the hikes sent to the watch
    /// changed, which the next write reads as they stand. Nothing before the
    /// first library, which reads them anyway.
    mutating func sentHikesChanged() {
        if latest != nil { isPending = true }
    }

    /// Writes the pending library through `write`, with the switches as
    /// `defaults` holds them now, and counts it sent only once `write`
    /// returns. A throw leaves it pending and the last switches taken as
    /// they were. Nothing pending writes nothing.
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
    /// The switches as `defaults` holds them now.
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
