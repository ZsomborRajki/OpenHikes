//
//  OpenHikesView+GPXImport.swift
//  OpenHikes
//
//  Picked and opened .gpx files becoming hikes, and the alerts that say what
//  did not come along.
//

import OpenHikesData
import SwiftUI

// MARK: - GPX import

extension OpenHikesView {
    /// Imports the picked .gpx files. The ones that could not become a hike,
    /// and the ones kept without every place, are each reported once for the
    /// lot.
    func importGPX(from urls: [URL]) {
        Task {
            var failures: [HikeImportFailure.FileFailure] = []
            var cut: [HikeImportPlaceNotice.File] = []
            for (url, outcome) in zip(urls, await importFiles(urls)) {
                if outcome.placesPastLimit > 0 {
                    cut.append(.init(fileName: url.lastPathComponent, placesPastLimit: outcome.placesPastLimit))
                }
                guard case let .refused(failure) = outcome else { continue }
                failures.append(
                    HikeImportFailure.FileFailure(
                        fileName: url.lastPathComponent,
                        reason: failure.errorDescription ?? ""
                    )
                )
            }
            guard urls.count > 1 else { return }
            if !failures.isEmpty { importReport.failure = .several(failures) }
            if !cut.isEmpty { importReport.placeNotice = HikeImportPlaceNotice(files: cut) }
        }
    }

    func importRequestedGPXFixture() async {
        guard !didProcessLaunchFixture,
              let name = AppLaunchEnvironment.launch.importedGPXFixtureName else { return }
        didProcessLaunchFixture = true
        guard let url = Bundle.main.url(forResource: name, withExtension: "gpx") else {
            importReport.failure = .file(.unreadable)
            return
        }
        let hike = await importFiles([url]).first?.hike
        await seedRequestedPhotos(for: hike)
        seedRequestedWalks(for: hike)
    }

    /// Imports the files of one act of the hiker's, and leaves the map on the
    /// last hike they became: see ``HikeImportBatch``.
    ///
    /// Hands back what became of each, whether or not a hike of theirs won the
    /// selection: reading the selection afterwards would give a caller whatever
    /// won the race. A lone file's refusal or cut is reported here, and those
    /// of several are left to the caller, which gathers them into one alert.
    func importFiles(_ urls: [URL]) async -> [HikeImportOutcome] {
        await HikeImportBatch(
            sheet: sheet,
            selectedHike: $selectedHike,
            gate: { importSelectionGate },
            currentRecordingHikeID: { currentRecordingHikeID },
            importFile: { await performImport(from: $0, reportsOutcome: urls.count == 1) }
        )
        .run(urls)
    }

    /// Canceled when the hiker chose none of a file's tracks, which is nothing
    /// to report.
    private func performImport(from url: URL, reportsOutcome: Bool) async -> HikeImportOutcome {
        let importedHike: Hike
        let placesPastLimit: Int
        // Typed, so that the catch below cannot quietly widen to `any Error`.
        do throws(HikeImportFailure) {
            let choice = gpxTrackChoice
            let kept = try await HikeImport.hikes(from: url, into: modelContext) { tracks, unplaced in
                await choice.ask(fileName: url.lastPathComponent, tracks: tracks, unplacedWaypoints: unplaced)
            }
            guard let first = kept.hikes.first else { return .canceled }
            importedHike = first
            placesPastLimit = kept.unannouncedPlacesPastLimit
        } catch {
            if reportsOutcome { importReport.failure = error }
            return .refused(error)
        }
        if reportsOutcome, placesPastLimit > 0 {
            importReport.placeNotice = HikeImportPlaceNotice(
                files: [.init(fileName: url.lastPathComponent, placesPastLimit: placesPastLimit)]
            )
        }
        return .imported(importedHike, placesPastLimit: placesPastLimit)
    }
}
