//
//  OfflineCountries+Opening.swift
//  OpenHikes
//
//  The opening of the downloaded areas' archives, off the main actor, for
//  the map and the searches to read: what ``OfflineCountries`` hands to
//  ``OfflineCountryArchives`` at every launch and after every change to what
//  is installed. Each area opens the files its record says are on the
//  device, the heights among them where it has them.
//

import Foundation
import os

extension OfflineCountries {
    /// What an opening of the archives made of the index: the areas the map
    /// draws, and the files that would not open.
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
            guard let basemap = opened[.basemap] else { continue }
            opening.countries.append(OfflineCountryArchives.Country(
                id: id,
                bounds: record.country.bounds,
                basemap: basemap,
                extras: opened[.extras],
                record: record,
                detail: opened[.detail],
                detailExtras: opened[.detailExtras],
                trails: opened[.trails],
                elevation: opened[.elevation],
                routing: opened[.routing],
                places: opened[.places]
            ))
        }
        return opening
    }
}

// MARK: - The launch's opening

extension OfflineCountries {
    /// Returns once the launch has opened the archives, or once `bound` has
    /// passed, whichever is first; at once for a launch with no archives.
    ///
    /// For a reader that runs at launch and reads once: until the archives
    /// open they hold nothing, and a read would take every area for one
    /// with nothing downloaded. A recording the launch's recovery saves
    /// reads its trail graph so (``HikeRecorder/downloadsOpened``). A reader
    /// that can read again is told instead (``downloadsDidOpen``), and never
    /// waits. A launch that cannot read the index opens nothing, and its
    /// reader goes on at the bound.
    func launchOpening(within bound: Duration) async {
        await launchOpened.wait(atMost: bound)
    }

    /// Whether the archives have opened since the launch, and who is waiting
    /// for them to.
    final class LaunchOpening {
        private var isOpen: Bool
        private var waiters: [UUID: CheckedContinuation<Void, Never>] = [:]

        init(isOpen: Bool) {
            self.isOpen = isOpen
        }

        /// Lets every waiter go, and every later one at once.
        func open() {
            isOpen = true
            let opened = waiters.values
            waiters = [:]
            opened.forEach { $0.resume() }
        }

        /// Returns once ``open()`` is called, or once `bound` has passed.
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
