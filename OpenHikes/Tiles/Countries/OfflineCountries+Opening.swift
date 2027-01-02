//
//  OfflineCountries+Opening.swift
//  OpenHikes
//
//  The opening of the downloaded areas' archives, off the main actor: what
//  ``OfflineCountries`` hands to ``OfflineCountryArchives`` at every launch and
//  after every change to what is installed.
//

import Foundation
import os

extension OfflineCountries {
    /// The areas the map draws, and the files that would not open.
    nonisolated struct Opening: Sendable {
        var countries: [OfflineCountryArchives.Country] = []
        var unopenable: [String: Set<OfflineCountryManifest.Role>] = [:]
    }

    /// Opens every file the index names. An area whose basemap will not open
    /// is on no map, and one whose other files will not open is drawn
    /// without them.
    @concurrent
    static func open(_ records: [Record], in store: OfflineCountryStore) async -> Opening {
        var opening = Opening()
        for record in records {
            let id = record.country.id
            var failed = Set<OfflineCountryManifest.Role>()
            var opened: [OfflineCountryManifest.Role: PMTilesArchive] = [:]
            for file in record.files {
                do {
                    opened[file.role] = try PMTilesArchive(contentsOf: store.fileURL(for: file))
                } catch {
                    let reason = String(describing: error)
                    logger.error("Opening \(file.fileName, privacy: .public): \(reason, privacy: .public)")
                    failed.insert(file.role)
                }
            }
            if !failed.isEmpty { opening.unopenable[id] = failed }
            guard opened[.basemap] != nil else { continue }
            opening.countries.append(OfflineCountryArchives.Country(record: record, archives: opened))
        }
        return opening
    }
}

// MARK: - The store, off the main actor

extension OfflineCountries {
    @concurrent
    static func sweep(
        _ store: OfflineCountryStore,
        keeping records: [Record],
        pending: [OfflineCountryStore.Pending]
    ) async {
        store.sweep(keeping: records, pending: pending)
    }

    @concurrent
    static func cachedManifest(in store: OfflineCountryStore) async -> OfflineCountryManifest? {
        store.cachedManifest()
    }

    @concurrent
    static func cache(_ manifest: OfflineCountryManifest, in store: OfflineCountryStore) async {
        try? store.cache(manifest)
    }
}

// MARK: - The launch's opening

extension OfflineCountries {
    /// Returns once the launch has opened the archives, or once `bound` has
    /// passed; at once for a launch with no archives.
    ///
    /// For a reader that runs at launch and reads once
    /// (``HikeRecorder/downloadsOpened``): until the archives open, a read
    /// would take every area for one with nothing downloaded. A reader that can
    /// read again is told instead (``downloadsDidOpen``). A launch that cannot
    /// read the index opens nothing, so its reader goes on at the bound.
    func launchOpening(within bound: Duration) async {
        await launchOpened.wait(atMost: bound)
    }

    /// Whether the archives have opened since the launch, and who is waiting.
    final class LaunchOpening {
        private var isOpen: Bool
        private var waiters: [UUID: CheckedContinuation<Void, Never>] = [:]

        init(isOpen: Bool) {
            self.isOpen = isOpen
        }

        func open() {
            isOpen = true
            let opened = waiters.values
            waiters = [:]
            opened.forEach { $0.resume() }
        }

        func wait(atMost bound: Duration) async {
            guard !isOpen else { return }
            let id = UUID()
            await withCheckedContinuation { continuation in
                waiters[id] = continuation
                Task { [weak self] in
                    try? await Task.sleep(for: bound)
                    self?.waiters.removeValue(forKey: id)?.resume()
                }
            }
        }
    }
}
