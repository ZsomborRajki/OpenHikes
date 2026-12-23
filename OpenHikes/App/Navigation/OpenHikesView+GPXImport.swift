//
//  OpenHikesView+GPXImport.swift
//  OpenHikes
//
//  A picked or opened .gpx file becoming hikes, and the selection that race
//  competes for.
//

import OpenHikesData
import SwiftUI

// MARK: - GPX import

extension OpenHikesView {
    /// Imports the picked .gpx files one after another, and leaves the last of
    /// them on the map. The ones that could not become a hike, and the ones
    /// kept without every place, are each reported once for the lot.
    func importGPX(from urls: [URL]) {
        Task {
            var failures: [HikeImportFailure.FileFailure] = []
            var cut: [HikeImportPlaceNotice.File] = []
            for url in urls {
                let outcome = await performImport(from: url, reportsOutcome: urls.count == 1)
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
              let name = AppLaunchEnvironment.importedGPXFixtureName else { return }
        didProcessLaunchFixture = true
        guard let url = Bundle.main.url(forResource: name, withExtension: "gpx") else {
            importReport.failure = .file(.unreadable)
            return
        }
        let outcome = await performImport(from: url)
        await seedRequestedPhotos(for: outcome.hike)
        seedRequestedWalks(for: outcome.hike)
    }

    /// Imports `url`, and hands back the hike it persisted, whether or not
    /// that hike won the selection: reading the selection afterwards would
    /// give a caller whatever won the race.
    ///
    /// Canceled when the hiker chose none of a file's tracks, which is nothing
    /// to report. A failure is carried out as well as shown, because what a
    /// caller may do with the file next depends on which it was: see
    /// ``HikeImportOutcome``.
    ///
    /// - Parameter reportsOutcome: whether a refusal or a cut raises its alert
    ///   here, or is left to a caller that is gathering several into one.
    func performImport(from url: URL, reportsOutcome: Bool = true) async -> HikeImportOutcome {
        let selectionToken = importSelectionGate.token(
            selectedHikeID: selectedHike?.id,
            path: sheet.path
        )
        #if DEBUG
        // Losing this race needs a selection change inside the moment a GPX
        // parse takes, which automation cannot aim at: see
        // ``AppLaunchEnvironment/losesImportSelection``.
        if AppLaunchEnvironment.losesImportSelection {
            importSelectionGate.invalidate()
        }
        #endif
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
        let outcome = HikeImportOutcome.imported(importedHike, placesPastLimit: placesPastLimit)

        // The imported row stays when another action won the selection race.
        // Only its attempt to take over the map and the sheet is dropped.
        guard importSelectionGate.permits(
            token: selectionToken,
            selectedHikeID: selectedHike?.id,
            path: sheet.path,
            currentRecordingHikeID: currentRecordingHikeID,
            recordingPresented: sheet.isRecordingPresented
        ) else { return outcome }
        selectedHike = importedHike
        // The selection draws the imported route; expanding reveals it.
        sheet.makeRoomForTheMap()
        return outcome
    }
}
