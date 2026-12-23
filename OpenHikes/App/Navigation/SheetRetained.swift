//
//  SheetRetained.swift
//  OpenHikes
//
//  What the screens on the sheet's stack keep for as long as their routes are
//  on it, and for the pop that takes one off.
//
//  A turn of the phone builds every pushed screen again in the other host and
//  drops its `@State`, so what a screen must not lose there is an object
//  ``SheetPresentation`` keeps for it.
//
//  **A pop asks once more, after the route has gone.** `MapSheet` builds every
//  pushed screen in one closure that reads the path, so a change of path builds
//  the screen sliding out too, and a new object there would show it reset. So
//  what a change of path lets go of is kept aside until the next change. A route
//  pushed again is such a change, and starts over.
//

/// What a pushed screen keeps for as long as its route is on the path. Asked
/// for with ``SheetPresentation/session(for:making:)``.
protocol SheetSession: AnyObject {
    /// The route has left the path: stop what is still running. The screen is
    /// drawn from this object once more, on its way out.
    ///
    /// No default, so that a new object has to say what stopping it means. One
    /// with nothing to stop writes an empty body and why.
    func end()
}

/// What a session is kept by. The kind is the type asked for, so two kinds on
/// one route do not take each other's place, and neither do two
/// specializations of one generic class.
struct SheetSessionKey: Hashable {
    let route: SheetRoute
    let kind: ObjectIdentifier
}

/// Objects, kept per key while the path holds the key.
struct SheetRetained<Key: Hashable, Value> {
    private var kept: [Key: Value] = [:]
    /// What the last change of path let go of, for the screens it is taking
    /// away.
    private var released: [Key: Value] = [:]

    /// The object kept for `key`, or the one its route has just left with.
    /// One set here is kept from now on.
    subscript(key: Key) -> Value? {
        get { kept[key] ?? released[key] }
        set { kept[key] = newValue }
    }

    /// Lets go of every key the path no longer holds, keeping it aside until
    /// the next call.
    ///
    /// - Returns: What was let go of, for the caller to stop.
    mutating func release(keeping isOnPath: (Key) -> Bool) -> [Value] {
        released = kept.filter { !isOnPath($0.key) }
        kept = kept.filter { isOnPath($0.key) }
        return Array(released.values)
    }
}
