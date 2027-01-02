//
//  HikeOfflineCountryTile.swift
//  OpenHikes
//
//  The hike screen's *Offline* tile on the OpenHikes map, which downloads the
//  areas the trail passes through rather than its tiles. *Saved* is the whole
//  trail inside areas on the device, and *Partly Saved* all of them down with
//  some of it in none (``OfflineRouteCoverage``).
//
//  - Which areas a trail crosses is worked out off the main actor, because
//    every walked leg is tested against the outlines near it.
//  - It is keyed on ``OfflineCountries/catalogRevision`` and not on the areas'
//    codes, which a new build keeps.
//  - A tap downloads the area as the list has it now, looked up by its code, so
//    a dialog opened before the list moved on never asks for a build the server
//    has deleted.
//  - With no model in the environment, as in a preview, the tile is disabled.
//

import OpenHikesData
import OpenHikesShared
import SwiftUI

struct HikeOfflineCountryTile: View {
    let line: ShownLine

    @Environment(OpenHikesModel.self) private var appModel: OpenHikesModel?
    @State private var coverage = OfflineRouteCoverage()
    @State private var isAsking = false

    var body: some View {
        let countries = appModel?.offlineCountries
        let missing = countries?.missing(from: coverage) ?? []
        let download = coverage.crossed.lazy.compactMap { countries?.downloads[$0.id] }.first
        let saving = countries?.saving(coverage) ?? .unsaved
        let key = TaskKey(line, catalog: countries?.catalogRevision)
        Button {
            if download != nil || !missing.isEmpty { isAsking = true }
        } label: {
            tile(download: download, saving: saving, canDownload: !missing.isEmpty)
        }
        .buttonStyle(.plain)
        .disabled(coverage.crossed.isEmpty)
        .accessibilityLabel("Save maps for offline use")
        .accessibilityValue(accessibilityValue(download: download, saving: saving))
        .accessibilityIdentifier("offline-country-button")
        .confirmationDialog("Offline Maps", isPresented: $isAsking, titleVisibility: .visible) {
            if let download, let countries {
                if download.hasFailed {
                    Button("Try Again") {
                        Task { await countries.retry(download.country.id) }
                    }
                }
                Button("Cancel Download", role: .destructive) {
                    countries.cancel(download.country.id)
                }
            } else if let countries {
                ForEach(missing) { country in
                    let name = OfflineCountries.fullName(of: country)
                    Button("Download \(name) · \(countries.byteCount(of: country).fileSizeText)") {
                        countries.downloadListed(country.id)
                    }
                }
            }
        } message: {
            if let failure = Self.failure(of: download) {
                Text(OfflineCountryRow.message(for: failure))
            } else {
                Text("The OpenHikes map draws a downloaded country with no signal. Downloads use Wi-Fi.")
            }
        }
        .task(id: key) {
            guard let countries, let route = key.route else { return }
            if countries.listPhase == .idle, countries.listsNothing { await countries.refreshList() }
            guard let measured = try? await countries.coverage(alongRoute: route),
                  !Task.isCancelled
            else { return }
            coverage = measured
        }
    }

    private static func failure(of download: OfflineCountryDownload?) -> OfflineCountries.Failure? {
        guard case let .failed(failure)? = download?.phase else { return nil }
        return failure
    }

    /// The line itself and not ``ShownLine/revision``, which its first landing
    /// does not move. Compared as ``WalkSummaryRouteKey`` compares it.
    struct TaskKey: Equatable {
        /// `nil` until the line has been read.
        let route: [RouteCoordinate]? // swiftlint:disable:this discouraged_optional_collection
        let catalog: Int?

        init(_ line: ShownLine, catalog: Int?) {
            route = line.current?.route
            self.catalog = catalog
        }
    }

    @ViewBuilder
    private func tile(download: OfflineCountryDownload?, saving: OfflineRouteSaving, canDownload: Bool)
        -> some View {
        if let download, !download.hasFailed {
            ActionTile(
                title: Text(WidgetFormat.percent(download.fraction)),
                mark: .progress
            )
        } else if saving == .whole {
            ActionTile(title: Text("Saved"), mark: .icon("checkmark.circle.fill"), tint: .green)
        } else if download?.hasFailed == true {
            ActionTile(title: Text("Offline"), mark: .icon("exclamationmark.circle"), tint: .red)
        } else if saving == .part, !canDownload {
            ActionTile(title: Text("Partly Saved"), mark: .icon("circle.lefthalf.filled"), tint: .orange)
        } else {
            ActionTile(
                title: Text("Offline"),
                mark: .icon("arrow.down.circle"),
                tint: coverage.crossed.isEmpty ? .secondary : .accentColor
            )
        }
    }

    private func accessibilityValue(download: OfflineCountryDownload?, saving: OfflineRouteSaving) -> String {
        if let download, !download.hasFailed {
            return WidgetFormat.percent(download.fraction)
        }
        if saving != .whole, let failure = Self.failure(of: download) {
            return OfflineCountryRow.message(for: failure)
        }
        return switch saving {
        case .whole: String(localized: "Saved")
        case .part: String(localized: "Partly Saved")
        case .unsaved: String(localized: "Not saved")
        }
    }
}
