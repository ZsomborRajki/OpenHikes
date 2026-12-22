//
//  OfflineCountryRowState.swift
//  OpenHikes
//
//  Which one thing an area's row in *Offline Maps* is about, worked out once
//  a pass: what it says, whether it says it in red, and the button beside it
//  all follow from the same case. The button is ``OfflineCountryRow``'s own.
//

import Foundation

enum OfflineCountryRowState {
    case checking
    /// A file on the device would not open, and is offered again.
    case damaged
    case downloaded(OfflineCountryStore.Record)
    case downloading(OfflineCountryDownload)
    case failed(OfflineCountries.Failure)
    case offered(byteCount: Int64)
    /// The server has a newer build of the area on the device.
    case update(OfflineCountryManifest.Country, byteCount: Int64)
    case waitingForWiFi(OfflineCountryDownload)

    /// What the row says under the area's name.
    var status: String {
        switch self {
        case .waitingForWiFi: String(localized: "Waiting for Wi-Fi")
        case .downloading(let download): String(
            localized: "\(Self.bytes(download.writtenBytes)) of \(Self.bytes(download.byteCount))"
        )
        case .checking: String(localized: "Checking…")
        case .failed(let failure): OfflineCountryRow.message(for: failure)
        case let .update(_, byteCount): String(localized: "Update available · \(Self.bytes(byteCount))")
        case .damaged: OfflineCountryRow.message(for: .damaged)
        // Whether it has its heights, which the size alone would not say,
        // and which *Elevation Data* no longer says either: the switch is
        // what the hiker means to keep, not what is here.
        case .downloaded(let record) where record.hasElevation:
            String(localized: "Downloaded with elevation · \(Self.bytes(record.byteCount))")
        case .downloaded(let record):
            String(localized: "Downloaded without elevation · \(Self.bytes(record.byteCount))")
        case .offered(let byteCount): Self.bytes(byteCount)
        }
    }

    /// Whether the row says that something went wrong, which it does in red.
    var isFailure: Bool {
        switch self {
        case .failed, .damaged: true
        default: false
        }
    }

    private static func bytes(_ count: Int64) -> String { OfflineCountryRow.bytes(count) }
}

extension OfflineCountries {
    /// What the row of `country` is about. A download first, whatever is on
    /// the device; then an update ahead of a file that would not open, since
    /// it replaces every file.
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
