//
//  StorageSettings.swift
//  OpenHikes
//
//  The settings page for what the app keeps on the device: the four amounts
//  and their total, the auto-save switch that spends one of them, and the two
//  ways to take space back.
//
//  Clearing the cache costs nothing and deleting every saved tile does, so
//  each is a group with its own sentence under it. A launch that could not
//  open the saved hikes offers neither, and one sentence says why.
//

import OpenHikesData
import SwiftData
import SwiftUI

struct StorageSettings: View {
    @Environment(\.modelContext) private var modelContext
    /// For the saved hikes and the downloaded countries. From the environment,
    /// as ``OfflineCountriesSettingsRow`` reads it. A preview has none.
    @Environment(OpenHikesModel.self) private var appModel: OpenHikesModel?

    /// This page measures and deletes by the manifests, so tiles auto-saved
    /// since the last drain are folded in first.
    let autoSave: AutoSaveController

    /// Tile bytes on disk, split into offline coverage and browsing residue;
    /// `nil` until measured.
    @State private var usage: TileCache.DiskUsage?
    /// What the hikes' pictures cost on disk, thumbnails included; `nil` until
    /// measured.
    @State private var photoBytes: Int64?
    /// What the downloaded countries take on the disk; `nil` until measured,
    /// and where a file's size cannot be read. See
    /// ``OfflineCountries/storedByteCount()``.
    @State private var countryBytes: Int64?
    @State private var showDeleteAll = false

    static var title: String { String(localized: "Storage") }

    var body: some View {
        Form {
            StorageBreakdownSection(
                usage: usage,
                photoBytes: photoBytes,
                countryBytes: countryBytes,
                isMeasurable: !hikesAreUnavailable
            )
            AutoSaveTilesSection(autoSave: autoSave)
            if hikesAreUnavailable {
                unavailableSection
            } else {
                clearCacheSection
                deleteSection
            }
        }
        .navigationTitle(Self.title)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task { await refreshUsage() }
        .task { await refreshPhotoBytes() }
        .measuringOfflineCountries(appModel?.offlineCountries) { countryBytes = $0 }
    }

    private var hikesAreUnavailable: Bool { appModel?.storageIsDurable == false }

    /// Both buttons, disabled because nothing was measured.
    private var unavailableSection: some View {
        Section {
            clearCacheButton
            deleteAllButton
        } footer: {
            Text("""
            Your saved hikes couldn’t be opened, so OpenHikes can’t tell which maps belong to them. \
            Quit and reopen OpenHikes to try again.
            """)
        }
    }

    private var clearCacheButton: some View {
        Button("Clear Map Cache", action: clearMapCache)
            .disabled((usage?.unclaimed ?? 0) == 0)
    }

    private var clearCacheSection: some View {
        Section {
            clearCacheButton
        } footer: {
            Text("""
            The map cache holds recently viewed maps, up to \(TileCache.cacheByteLimit.fileSizeText). \
            Clearing it doesn’t touch saved maps.
            """)
        }
    }

    private var deleteAllButton: some View {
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
    }

    private var deleteSection: some View {
        Section {
            deleteAllButton
        } footer: {
            Text("Your hikes lose their offline maps, and the map cache is cleared too.")
        }
    }

    /// Fetched when a caller acts rather than held in a `@Query`, which would
    /// re-run this page on every write to a hike, though it draws none.
    ///
    /// It throws because the callers spend the result as a tile claim set: see
    /// ``OpenHikesModel/savedLocalStates(in:)``.
    private func fetchLocalStates() throws -> [HikeLocalState] {
        guard let appModel else { throw SavedHikesUnavailable() }
        return try appModel.savedLocalStates(in: modelContext)
    }
}

// MARK: - Measuring and deleting

/// None of this draws anything.
private extension StorageSettings {
    /// The fetch the measurement and the cache clear take, with auto-save
    /// drained first. Tiles auto-saved in the last couple of seconds are on
    /// disk with no claim yet: unflushed, they would measure as cache, and a
    /// cache clear would delete them.
    func fetchLocalStatesAfterFlush() throws -> [HikeLocalState] {
        autoSave.flushPendingKeys()
        return try fetchLocalStates()
    }

    /// Leaves `usage` alone, and so the rows with no figure and both buttons
    /// disabled, when the claims cannot be established.
    func refreshUsage() async {
        guard let measurement = OfflineStorageActions.measureDiskUsage(
            in: .shared,
            fetchingLocalStates: fetchLocalStatesAfterFlush
        ) else { return }
        usage = await measurement.value
    }

    /// The photos are snapshotted here, where reading SwiftData is legal, and
    /// measured off the main actor, which ``HikePhotoStore/byteCount(of:)``
    /// asserts.
    func refreshPhotoBytes() async {
        guard let hikes = try? appModel?.savedHikes(in: modelContext) else { return }
        photoBytes = await Self.photoByteCount(
            of: hikes.flatMap(\.photos).map(HikePhotoStore.PhotoFiles.init)
        )
    }

    @concurrent
    static func photoByteCount(of files: [HikePhotoStore.PhotoFiles]) async -> Int64 {
        HikePhotoStore.shared.byteCount(of: files)
    }

    /// Both storage actions below report by re-measuring, never by assuming,
    /// because a delete can fail or free less than expected. `nil` in the
    /// meantime shows "…" and disables the buttons.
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
            fetchingLocalStates: fetchLocalStatesAfterFlush
        ) else { return }
        reportingUsage(after: sweep)
    }

    func deleteAllTiles() {
        // Before the manifests are cleared, and until their tiles are gone:
        // see ``AutoSaveController/beginStorageAction()``. Ended too where the
        // fetch failed and nothing was cleared.
        autoSave.beginStorageAction()
        guard let sweep = OfflineStorageActions.deleteAllTiles(
            in: .shared,
            fetchingLocalStates: fetchLocalStates
        ) else {
            autoSave.endStorageAction()
            return
        }
        reportingUsage(after: sweep)
        Task {
            await sweep.value
            autoSave.endStorageAction()
        }
    }
}
