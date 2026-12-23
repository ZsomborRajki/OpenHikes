//
//  HikeEntity+Reports.swift
//  OpenHikes
//
//  Builds a ``HikeEntity`` from the app's own report type, which stays in this
//  target with the store it describes.
//

import Foundation
import OpenHikesShared

/// `nonisolated` on the extension, because in an unannotated one CodeQL's older
/// Swift takes the `static` member for main-actor isolated (*CI* in AGENTS.md).
nonisolated extension HikeEntity {
    init(_ report: FinishedHikeReport) {
        self.init(
            id: report.id,
            name: report.title,
            date: report.date,
            distance: report.distance,
            duration: report.duration
        )
    }

    /// The same report as a row of the App Group's catalogue. Its name is
    /// ``FinishedHikeReport/title``, which is already the display name: a hike has
    /// to be offered under the name the hiker has seen.
    static func summary(of report: FinishedHikeReport) -> SharedHikeSummary {
        SharedHikeSummary(
            id: report.id,
            name: report.title,
            date: report.date,
            distanceMeters: report.distance.converted(to: .meters).value,
            durationSeconds: report.duration
        )
    }
}
