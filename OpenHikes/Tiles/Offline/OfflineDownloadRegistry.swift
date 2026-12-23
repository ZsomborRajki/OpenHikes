//
//  OfflineDownloadRegistry.swift
//  OpenHikes
//
//  Knows which downloads are in flight, so that what deletes durable tiles can
//  stand them down first. A run outlives its screen, and its newest tiles are
//  not claimed yet: left running, it would have them deleted and then claim
//  them, bringing back coverage the hiker had just deleted.
//
//  Cancelling bumps the run's generation, so it claims nothing further
//  (``OfflineTileDownloader/finalize(savedKeys:tiles:source:generation:)``).
//
//  Registrations are weak: a downloader belongs to the screen that made it.
//

import Foundation

final class OfflineDownloadRegistry {
    /// The app's registry. Injected, so a suite can hold its own.
    static let shared = OfflineDownloadRegistry()

    private struct Registration {
        weak var downloader: OfflineTileDownloader?
    }

    private var registrations: [Registration] = []

    /// Records a downloader that is starting a run, once however often it
    /// starts.
    func track(_ downloader: OfflineTileDownloader) {
        registrations.removeAll { $0.downloader == nil || $0.downloader === downloader }
        registrations.append(Registration(downloader: downloader))
    }

    /// Cancels every run still in flight, and returns how many there were. One
    /// that has ended is left alone: cancelling it would clear a result the
    /// hiker is still reading.
    @discardableResult func standDown() -> Int {
        let live = registrations.compactMap(\.downloader)
        registrations = live.map { Registration(downloader: $0) }
        let running = live.filter(\.isRunning)
        for downloader in running {
            downloader.cancel()
        }
        return running.count
    }
}

@MainActor
extension OfflineTileDownloader {
    /// Whether this downloader has tiles landing, or a plan waiting on the
    /// space confirmation.
    var isRunning: Bool {
        switch phase {
        case .downloading, .needsSpace: true
        case .failed, .finished, .idle: false
        }
    }
}
