//
//  RowsSavedHere.swift
//  OpenHikes
//
//  The rows the main context saved since a task last asked, which a look at
//  the store's history leaves out until it holds a token (see
//  `StoreSaves.swift`). Each such save wakes the task, as a save by any other
//  context does. Two tasks ask: the library's lines on the map, about hikes
//  (`LibraryLines.swift`), and *Totals* and *History*, about hikes and their
//  walks (`ShownLibrary.swift`). Only the models a task names are kept, so a save
//  of anything else neither wakes it nor names a row.
//

import Foundation
import SwiftData

/// The rows of some models that the main context saved since the task last
/// asked. Made when the task starts and gone when it ends, observer and all.
@MainActor
final class RowsSavedHere {
    private let saves: StoreSaves
    private var rows: Set<PersistentIdentifier> = []
    /// Removed by the `isolated deinit` below, on the main actor.
    private var observer: (any NSObjectProtocol)?

    /// - Parameters:
    ///   - models: The models whose rows are kept. A save of no row of
    ///     theirs is let go on the thread that posted it.
    ///   - saves: What each kept save wakes.
    init(by mainContext: ModelContext, of models: [any PersistentModel.Type], waking saves: StoreSaves) {
        self.saves = saves
        let entities = Set(models.map { Schema.entityName(for: $0) })
        observer = NotificationCenter.default.addObserver(
            forName: ModelContext.didSave,
            object: mainContext,
            queue: nil
        ) { [weak self] note in
            let saved = Self.rows(of: entities, savedIn: note)
            guard !saved.isEmpty else { return }
            let owner = self
            onMainActor { owner?.didSave(saved) }
        }
    }

    isolated deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    /// Hands over the rows saved since the last call.
    func take() -> Set<PersistentIdentifier> {
        defer { rows = [] }
        return rows
    }

    private func didSave(_ saved: Set<PersistentIdentifier>) {
        rows.formUnion(saved)
        saves.wake()
    }

    /// The rows of `entities` a save inserted, updated or deleted. Read on
    /// the thread that posted it, and reduced to values before anything hops.
    nonisolated private static func rows(
        of entities: Set<String>,
        savedIn note: Notification
    ) -> Set<PersistentIdentifier> {
        let keys: [ModelContext.NotificationKey] = [.insertedIdentifiers, .updatedIdentifiers, .deletedIdentifiers]
        return Set(keys.flatMap { key in
            (note.userInfo?[key.rawValue] as? [PersistentIdentifier] ?? []).filter { entities.contains($0.entityName) }
        })
    }
}
