//
//  HikeImportReport.swift
//  OpenHikes
//
//  What the map screen has left to say about the files the hiker imported.
//
//  One value rather than two, so that the notice can wait for a failure raised
//  by the same pick of several files: SwiftUI presents one alert at a time, and
//  an alert raised while another is up is lost.
//

import Foundation

/// The map screen's import alerts. See ``MapScreenAlerts``.
struct HikeImportReport: Equatable {
    var failure: HikeImportFailure?
    var placeNotice: HikeImportPlaceNotice?
}

/// That an import kept its hikes but not the places past
/// ``GPXImport/maximumPlaces``, or the photographs past
/// ``GPXImport/maximumPhotographs``. Only for a file of one track, because the
/// confirmation of several says it before anything lands
/// (``GPXTrackChoiceSheet/leftOutNote(offTrack:pastPlaceLimit:)``).
struct HikeImportPlaceNotice: Equatable {
    struct File: Equatable {
        let fileName: String
        let placesPastLimit: Int
    }

    let files: [File]

    var message: String {
        if files.count == 1, let only = files.first {
            return Self.sentence(only.placesPastLimit)
        }
        return files.map { "\($0.fileName): \(Self.sentence($0.placesPastLimit))" }.joined(separator: "\n")
    }

    /// The confirmation footer's words for the same cut, said of a track
    /// already imported.
    static func sentence(_ placesPastLimit: Int) -> String {
        String(
            localized: """
                \(placesPastLimit) more places lie on this track but weren’t imported, \
                because one file can bring only so many.
                """
        )
    }
}
