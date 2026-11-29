//
//  StorageSettings.swift
//  OpenHikes
//
//  The settings page for what the app keeps on the device: the four amounts
//  and their total, the auto-save switch that spends one of them, and the
//  two ways to take space back.
//
//  The amounts are four and not one. The tiles the hikes are keeping for
//  offline use and the ones the map merely happened to draw used to be added
//  together and labelled "Downloaded tiles", which read as a single pile of
//  deliberately-saved data and left the total permanently ahead of what any
//  hike could account for — or delete.
//
//  Clearing the cache and deleting every saved tile are a group each, with
//  the sentence that says what each costs under it: one is free and the
//  other is not, and one footer over both made a hiker read to the end to
//  find out which.
//

import OpenHikesData
import SwiftData
import SwiftUI

struct StorageSettings: View {
    @Environment(\.modelContext) private var modelContext
    /// For the downloaded countries, which the model owns. From the
    /// environment, as ``OfflineCountriesSettingsRow`` reads it, so the menu
    /// hands this page nothing for it; a preview, which has no model, has
    /// none.
    @Environment(OpenHikesModel.self) private var appModel: OpenHikesModel?

    /// Needed to fold in tiles auto-saved since the last drain before anything
    /// here reads the manifests — this page both measures and deletes by
    /// them — and told when its switch moves, by ``AutoSaveTilesSection``.
    let autoSave: AutoSaveController

    /// Tile bytes on disk, split into offline coverage and browsing residue;
    /// `nil` until measured.
    @State private var usage: TileCache.DiskUsage?
    /// What the hikes' pictures cost on disk, thumbnails included; `nil` until
    /// measured. Separate from ``usage`` because it is measured from SwiftData
    /// rather than by enumerating a tile directory.
    @State private var photoBytes: Int64?
    /// What the downloaded countries take on the disk, measured; `nil` until
    /// then, and where a file's size cannot be read. Never the index's own
    /// figure — see ``OfflineCountries/storedByteCount()``.
    @State private var countryBytes: Int64?
    @State private var showDeleteAll = false

    static var title: String { String(localized: "Storage") }

    var body: some View {
        Form {
            StorageBreakdownSection(usage: usage, photoBytes: photoBytes, countryBytes: countryBytes)
            AutoSaveTilesSection(autoSave: autoSave)
            clearCacheSection
            deleteSection
        }
        .navigationTitle(Self.title)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task { await refreshUsage() }
        .task { await refreshPhotoBytes() }
        // Again whenever the areas' files change, a repair under the open
        // page included, and each time the page comes back.
        .task(id: appModel?.offlineCountries.storedRevision) { await refreshCountryBytes() }
    }

    private var clearCacheSection: some View {
        Section {
            Button("Clear Map Cache", action: clearMapCache)
                .disabled((usage?.unclaimed ?? 0) == 0)
        } footer: {
            Text("""
            The map cache holds recently viewed maps, up to \(Self.byteText(TileCache.cacheByteLimit)). \
            Clearing it doesn’t touch saved maps.
            """)
        }
    }

    private var deleteSection: some View {
        Section {
            Button(role: .destructive) {
                showDeleteAll = true
            } label: {
                Text("Delete All Saved Tiles")
            }
            .disabled((usage?.total ?? 0) == 0)
            .confirmationDialog(
                "Delete every saved map tile?",
                isPresented: $showDeleteAll,
                titleVisibility: .visible
            ) {
                Button("Delete All", role: .destructive) { deleteAllTiles() }
                Button("Cancel", role: .cancel) { /* intentionally empty */ }
            } message: {
                Text("""
                Your hikes lose their offline maps, and the map cache is cleared too. Tiles \
                re-download when you view maps online again.
                """)
            }
        } footer: {
            Text("Your hikes lose their offline maps, and the map cache is cleared too.")
        }
    }

    /// Fetched on demand rather than held in a `@Query`.
    ///
    /// `@Query` is a `DynamicProperty`: it invalidates the view that *declares*
    /// it on any write to the queried type, whether or not the body reads the
    /// results. This body renders no hike at all — the hikes are wanted by the
    /// storage measurement and the two delete actions, none of which is a
    /// render — so a query would be an input this page did not want.
    ///
    /// A fetch is also the more correct of the two. Every caller wants a
    /// snapshot at the moment it acts, and a fetch taken then cannot be a pass
    /// behind the store the way a captured query result can.
    ///
    /// It throws for the reason the launch sweeps' fetch does: two of the
    /// three callers spend the result as a tile *claim set*, and `?? []` is
    /// not a cautious reading of a failed fetch there — it is the reading that
    /// says every tile on the device is unclaimed.
    private func fetchHikes() throws -> [Hike] {
        try modelContext.fetch(FetchDescriptor<Hike>())
    }
}

// MARK: - Measuring and deleting

/// The disk accounting behind the page: snapshotting claims on the main
/// actor, then measuring and deleting off it. Kept apart from the view above
/// because none of it draws anything.
private extension StorageSettings {
    /// The fetch the measurement and the cache clear take, with auto-save
    /// drained first.
    ///
    /// Tiles auto-saved in the last couple of seconds are on disk with nothing
    /// in SwiftData pointing at them yet. Unflushed, they measure as cache
    /// and — worse — a cache clear would delete them. Folded into the fetch so
    /// that it happens on the main actor at the moment the claims are taken,
    /// and so neither call site can forget it.
    func fetchHikesAfterFlush() throws -> [Hike] {
        autoSave.flushPendingKeys()
        return try fetchHikes()
    }

    /// Leaves `usage` alone — and so the rows at "…" and both buttons
    /// disabled — when the claims cannot be established. See
    /// ``OfflineStorageActions/measureDiskUsage(in:fetchingHikes:)``.
    func refreshUsage() async {
        guard let measurement = OfflineStorageActions.measureDiskUsage(
            in: .shared,
            fetchingHikes: fetchHikesAfterFlush
        ) else { return }
        usage = await measurement.value
    }

    /// Measured off the main actor for the same reason the tile numbers are:
    /// ``HikePhotoStore/byteCount(of:)`` stats two files per photo and asserts
    /// it is not on the main thread. The photos are snapshotted here, where
    /// reading SwiftData is legal, and only the array crosses.
    func refreshPhotoBytes() async {
        guard let hikes = try? fetchHikes() else { return }
        photoBytes = await Self.photoByteCount(
            of: hikes.flatMap(\.photos).map(HikePhotoStore.PhotoFiles.init)
        )
    }

    @concurrent
    static func photoByteCount(of files: [HikePhotoStore.PhotoFiles]) async -> Int64 {
        HikePhotoStore.shared.byteCount(of: files)
    }

    /// Nothing where there is no model to ask, which is a preview: a total
    /// that waited on it would never be drawn. A measurement the files
    /// changed under is dropped for the one the change starts — see
    /// ``OfflineCountries/measureStoredBytes(_:)``.
    func refreshCountryBytes() async {
        guard let countries = appModel?.offlineCountries else {
            countryBytes = 0
            return
        }
        await countries.measureStoredBytes { countryBytes = $0 }
    }

    /// Both storage actions below report by re-measuring, never by assuming.
    ///
    /// They used to write the expected result into `usage` before the detached
    /// delete had run, and nothing refreshed afterwards — so a delete that
    /// failed, or freed less than expected, left the screen claiming zero bytes
    /// until the sheet was reopened. `nil` in the meantime is the "…" the rows
    /// already show before the first measurement, which also disables the
    /// buttons while the work is in flight.
    func reportingUsage(after sweep: Task<Void, Never>) {
        usage = nil
        Task(priority: .utility) {
            await sweep.value
            await refreshUsage()
        }
    }

    func clearMapCache() {
        guard let sweep = OfflineStorageActions.clearMapCache(
            in: .shared,
            fetchingHikes: fetchHikesAfterFlush
        ) else { return }
        reportingUsage(after: sweep)
    }

    func deleteAllTiles() {
        // Before the manifests are cleared, and until their tiles are gone:
        // see ``AutoSaveController/beginStorageAction()``. Back on afterwards
        // for whatever is selected by then, where the switch has it on —
        // including on the path where the fetch failed and nothing was
        // cleared at all.
        autoSave.beginStorageAction()
        guard let sweep = OfflineStorageActions.deleteAllTiles(in: .shared, fetchingHikes: fetchHikes) else {
            autoSave.endStorageAction()
            return
        }
        reportingUsage(after: sweep)
        Task {
            await sweep.value
            autoSave.endStorageAction()
        }
    }

    /// `nonisolated`: passed as a bare function reference to `Optional.map`,
    /// which (unlike a closure literal) doesn't inherit the view's actor
    /// isolation. Doesn't touch any actor-isolated state, so this is safe.
    nonisolated static func byteText(_ bytes: Int64) -> String {
        bytes.formatted(.byteCount(style: .file))
    }
}
