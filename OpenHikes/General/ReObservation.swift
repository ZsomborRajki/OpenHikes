//
//  ReObservation.swift
//  OpenHikes
//
//  Watching an `@Observable` from outside SwiftUI, for as long as the watcher
//  lives. `withObservationTracking` fires once and then forgets, so every
//  continuous observation is a loop: apply what changed, then register again.
//
//  **A caller applies first and registers second**, because the state that is
//  already there needs a pass too, and **calls itself back** from `onChange`.
//  One that does not is silently forgotten, with no error and no log.
//
//  The references are weak, because the handler outlives what it watches, and
//  each is read into a local before the hop. The hop is needed because
//  `onChange` is `@Sendable`, arrives wherever the write happened, and fires
//  mid-mutation.
//

import Observation

/// Watches `keys` on behalf of two objects, then hands both back on the main
/// actor when something changes. If either is gone by then, the loop ends.
@MainActor
func reobserving<Owner: AnyObject & Sendable, Subject: AnyObject & Sendable>(
    _ owner: Owner,
    _ subject: Subject,
    tracking keys: () -> Void,
    onChange body: @escaping @MainActor @Sendable (Owner, Subject) -> Void
) {
    withObservationTracking(keys) { [weak owner, weak subject] in
        let heldOwner = owner
        let heldSubject = subject
        Task { @MainActor in
            guard let heldOwner, let heldSubject else { return }
            body(heldOwner, heldSubject)
        }
    }
}

/// The same, for the map's observations: a coordinator, the map view it draws
/// into, and the model it is watching, each separately weak.
@MainActor
func reobserving<Owner: AnyObject & Sendable, View: AnyObject & Sendable, Subject: AnyObject & Sendable>(
    _ owner: Owner,
    _ view: View,
    _ subject: Subject,
    tracking keys: () -> Void,
    onChange body: @escaping @MainActor @Sendable (Owner, View, Subject) -> Void
) {
    withObservationTracking(keys) { [weak owner, weak view, weak subject] in
        let heldOwner = owner
        let heldView = view
        let heldSubject = subject
        Task { @MainActor in
            guard let heldOwner, let heldView, let heldSubject else { return }
            body(heldOwner, heldView, heldSubject)
        }
    }
}

/// The one-object case: something watching its own state.
@MainActor
func reobserving<Owner: AnyObject & Sendable>(
    _ owner: Owner,
    tracking keys: () -> Void,
    onChange body: @escaping @MainActor @Sendable (Owner) -> Void
) {
    withObservationTracking(keys) { [weak owner] in
        let heldOwner = owner
        Task { @MainActor in
            guard let heldOwner else { return }
            body(heldOwner)
        }
    }
}
