//
//  ModelConfiguration+OpenHikes.swift
//  OpenHikes
//
//  Every SwiftData store this app opens. ``Hike`` lives in one SwiftData
//  mirrors to the user's private CloudKit database, and ``HikeLocalState`` in
//  one it does not, because mirroring syncs whole rows and what this device
//  has on its disk must not reach another.
//
//  Opened only here: a store opened carelessly elsewhere is no compile error
//  but a silent sync of the whole of it.
//
//  Both turn the automatic App Group location off. Only the app opens these
//  databases, and a SQLite lock held in the shared container at suspension can
//  terminate the app with `0xdead10cc`.
//
//  Mirroring refuses a store that has a mandatory attribute with no default,
//  or a uniqueness constraint.
//

import Foundation
import OpenHikesData
import SwiftData

extension ModelConfiguration {
    /// The mirrored store: hikes, their metadata, their routes and their photo
    /// metadata.
    ///
    /// - Parameter syncsToCloud: False for a store that must never reach
    ///   iCloud, and for the user's own switch, which is read once at launch
    ///   because a `ModelConfiguration` is fixed for the life of its
    ///   container: see ``CloudSyncCoordinator/pendingRelaunch``.
    static func openHikes(
        schema: Schema,
        isStoredInMemoryOnly: Bool = false,
        syncsToCloud: Bool = true
    ) -> ModelConfiguration {
        ModelConfiguration(
            "Hikes",
            schema: schema,
            isStoredInMemoryOnly: isStoredInMemoryOnly,
            groupContainer: .none,
            cloudKitDatabase: isStoredInMemoryOnly || !syncsToCloud ? .none : .automatic
        )
    }

    /// The unmirrored store: what this device has on its own disk. Always
    /// `.none`, with no parameter to say otherwise.
    static func openHikesLocal(
        schema: Schema,
        isStoredInMemoryOnly: Bool = false
    ) -> ModelConfiguration {
        ModelConfiguration(
            "HikeLocalState",
            schema: schema,
            isStoredInMemoryOnly: isStoredInMemoryOnly,
            groupContainer: .none,
            cloudKitDatabase: .none
        )
    }

    /// The hike store at a chosen location, for the suites that assert on what
    /// survives a reopen. Never mirrored.
    static func openHikes(schema: Schema, url: URL) -> ModelConfiguration {
        ModelConfiguration("Hikes", schema: schema, url: url, cloudKitDatabase: .none)
    }

    /// The sidecar store at a chosen location, alongside
    /// ``openHikes(schema:url:)``.
    static func openHikesLocal(schema: Schema, url: URL) -> ModelConfiguration {
        ModelConfiguration(
            "HikeLocalState",
            schema: schema,
            url: url,
            cloudKitDatabase: .none
        )
    }
}

extension ModelContainer {
    private static func schema(
        _ modelTypes: [any PersistentModel.Type],
        version: Schema.Version
    ) -> Schema {
        Schema(modelTypes, version: version)
    }

    /// The app's container: both stores, one context. A container built with
    /// only the mirrored half compiles, and fails at the first tile a hike
    /// tries to claim.
    static func openHikes(
        isStoredInMemoryOnly: Bool = false,
        syncsToCloud: Bool = true
    ) throws -> ModelContainer {
        let version = OpenHikesSchema.self
        return try ModelContainer(
            for: Schema(versionedSchema: version),
            configurations: .openHikes(
                schema: schema(version.hikeModels, version: version.versionIdentifier),
                isStoredInMemoryOnly: isStoredInMemoryOnly,
                syncsToCloud: syncsToCloud
            ),
            .openHikesLocal(
                schema: schema(version.localStateModels, version: version.versionIdentifier),
                isStoredInMemoryOnly: isStoredInMemoryOnly
            )
        )
    }

    /// Both stores at chosen locations, for the reopen suites.
    static func openHikes(url: URL, localURL: URL) throws -> ModelContainer {
        let version = OpenHikesSchema.self
        return try ModelContainer(
            for: Schema(versionedSchema: version),
            configurations: .openHikes(
                schema: schema(version.hikeModels, version: version.versionIdentifier),
                url: url
            ),
            .openHikesLocal(
                schema: schema(version.localStateModels, version: version.versionIdentifier),
                url: localURL
            )
        )
    }
}
