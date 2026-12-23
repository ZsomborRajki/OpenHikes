//
//  OfflineCountryRowState.swift
//  OpenHikes
//
//  Which one thing an area's row in *Offline Maps* is about: what it says,
//  whether in red, and the button beside it all follow from the same case.
//

import Foundation

enum OfflineCountryRowState {
    case checking
    case damaged
    case downloaded(OfflineCountryStore.Record)
    case downloading(OfflineCountryDownload)
    case failed(OfflineCountries.Failure)
    case offered(byteCount: Int64)
    case update(OfflineCountryManifest.Country, byteCount: Int64)
    case waitingForWiFi(OfflineCountryDownload)

    var status: String {
        switch self {
        case .waitingForWiFi: String(localized: "Waiting for Wi-Fi")
        case .downloading(let download): String(
            localized: "\(download.writtenBytes.fileSizeText) of \(download.byteCount.fileSizeText)"
        )
        case .checking: String(localized: "Checking…")
        case .failed(let failure): OfflineCountryRow.message(for: failure)
        case let .update(_, byteCount): String(localized: "Update available · \(byteCount.fileSizeText)")
        case .damaged: OfflineCountryRow.message(for: .damaged)
        // Whether it has its heights, which neither the size nor the switch
        // would say.
        case .downloaded(let record) where record.hasElevation:
            String(localized: "Downloaded with elevation · \(record.byteCount.fileSizeText)")
        case .downloaded(let record):
            String(localized: "Downloaded without elevation · \(record.byteCount.fileSizeText)")
        case .offered(let byteCount): byteCount.fileSizeText
        }
    }

    var isFailure: Bool {
        switch self {
        case .failed, .damaged: true
        default: false
        }
    }
}

extension OfflineCountries {
    /// What the row of `country` is about. An update goes ahead of a file that
    /// would not open, since it replaces every file.
    func rowState(of country: Country) -> OfflineCountryRowState {
        if let download = downloads[country.id] {
            return switch download.phase {
            case .waitingForWiFi: .waitingForWiFi(download)
            case .downloading: .downloading(download)
            case .checking: .checking
            case .failed(let failure): .failed(failure)
            }
        }
        if let update = update(for: country.id) { return .update(update, byteCount: byteCount(of: update)) }
        if needsRepair(country.id) { return .damaged }
        if let record = installed[country.id] { return .downloaded(record) }
        return .offered(byteCount: byteCount(of: country))
    }
}
