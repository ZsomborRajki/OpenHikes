//
//  OfflineCountryRowStateTests.swift
//  OpenHikesTests
//
//  What an area's row in *Offline Maps* is about, and what follows from it:
//  its words, whether they are red, and which case its button is drawn for.
//  The cases are held in their order, each over everything it stands before.
//

import Foundation
@testable import OpenHikes
import Testing

// swiftlint:disable no_magic_numbers

@MainActor
@Suite("Offline countries: what a row says and offers")
struct OfflineCountryRowStateTests {
    private let basemap = OfflineCountryFixture.archive(
        [VectorTileAddress(z: 0, x: 0, y: 0): Data("world".utf8)],
        maximumZoom: 0
    )

    /// A state's case, which is all its button is drawn from.
    private enum Kind {
        case checking, damaged, downloaded, downloading, failed, offered, update, waitingForWiFi
    }

    private func kind(of state: OfflineCountryRowState) -> Kind {
        switch state {
        case .waitingForWiFi: .waitingForWiFi
        case .downloading: .downloading
        case .checking: .checking
        case .failed: .failed
        case .update: .update
        case .damaged: .damaged
        case .downloaded: .downloaded
        case .offered: .offered
        }
    }

    private func expect(
        _ state: OfflineCountryRowState,
        is kind: Kind,
        saying status: String,
        isFailure: Bool = false,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        #expect(self.kind(of: state) == kind, sourceLocation: sourceLocation)
        #expect(state.status == status, sourceLocation: sourceLocation)
        #expect(state.isFailure == isFailure, sourceLocation: sourceLocation)
    }

    /// Slovenia on the device with `bytes` as its basemap's file, and
    /// `offered` on the server's list.
    private func launch(
        in directory: URL,
        holding country: OfflineCountryManifest.Country,
        as bytes: Data,
        offering offered: OfflineCountryManifest.Country,
        hasElevation: Bool = false
    ) async throws -> OfflineCountries {
        let store = OfflineCountryStore(directory: directory)
        try store.prepare()
        for file in country.files { try bytes.write(to: store.fileURL(for: file)) }
        try store.write(installed: [
            OfflineCountryStore.Record(country: country, installedAt: .now, hasElevation: hasElevation),
        ])
        return await OfflineCountryHarness.make(in: directory, offering: [offered]).countries
    }

    @Test("an area not on the device is offered at its size")
    func offered() async throws {
        try await OfflineCountryFixture.withDirectory { directory in
            let country = OfflineCountryFixture.country(bytes: basemap)
            let countries = await OfflineCountryHarness.make(in: directory, offering: [country]).countries

            let size = OfflineCountryRow.bytes(Int64(basemap.count))
            expect(countries.rowState(of: country), is: .offered, saying: size)
        }
    }

    @Test("a download's phase decides the row")
    func downloadPhases() async throws {
        try await OfflineCountryFixture.withDirectory { directory in
            let country = OfflineCountryFixture.country(bytes: basemap)
            let harness = await OfflineCountryHarness.make(in: directory, offering: [country])
            let countries = harness.countries
            countries.download(country)
            harness.downloader.progress(.basemap, 10)
            let download = try #require(countries.downloads["SI"])

            let (written, all) = (OfflineCountryRow.bytes(10), OfflineCountryRow.bytes(Int64(basemap.count)))
            expect(countries.rowState(of: country), is: .downloading, saying: "\(written) of \(all)")
            download.set(.waitingForWiFi)
            expect(countries.rowState(of: country), is: .waitingForWiFi, saying: "Waiting for Wi-Fi")
            download.set(.checking)
            expect(countries.rowState(of: country), is: .checking, saying: "Checking…")

            let failures: [(OfflineCountries.Failure, String)] = [
                (.connection, "Couldn’t download. Try again on Wi-Fi."),
                (.space, "Not enough free space."),
                (.damaged, "The download was damaged. Try again."),
                (.conserving, "Turn off Low Power Mode or let the device cool, then try again."),
            ]
            for (failure, message) in failures {
                download.set(.failed(failure))
                expect(countries.rowState(of: country), is: .failed, saying: message, isFailure: true)
            }
        }
    }

    @Test("an area on the device says whether it has its heights", arguments: [false, true])
    func downloaded(hasElevation: Bool) async throws {
        try await OfflineCountryFixture.withDirectory { directory in
            let country = OfflineCountryFixture.country(bytes: basemap, elevation: basemap)
            let countries = try await launch(
                in: directory,
                holding: country,
                as: basemap,
                offering: country,
                hasElevation: hasElevation
            )

            let size = OfflineCountryRow.bytes(Int64(basemap.count * (hasElevation ? 2 : 1)))
            let words = hasElevation ? "Downloaded with elevation" : "Downloaded without elevation"
            expect(countries.rowState(of: country), is: .downloaded, saying: "\(words) · \(size)")
        }
    }

    @Test("a file that will not open is said before the area being on the device is")
    func damaged() async throws {
        try await OfflineCountryFixture.withDirectory { directory in
            let country = OfflineCountryFixture.country(bytes: basemap)
            let countries = try await launch(
                in: directory,
                holding: country,
                as: basemap.prefix(16),
                offering: country
            )

            let message = "The download was damaged. Try again."
            expect(countries.rowState(of: country), is: .damaged, saying: message, isFailure: true)
        }
    }

    @Test("an update stands before a file that will not open, and a download before both")
    func updateThenDownload() async throws {
        try await OfflineCountryFixture.withDirectory { directory in
            let newer = OfflineCountryFixture.country(bytes: basemap, build: "20261201")
            let countries = try await launch(
                in: directory,
                holding: OfflineCountryFixture.country(bytes: basemap),
                as: basemap.prefix(16),
                offering: newer
            )
            try #require(countries.needsRepair("SI"))

            let size = OfflineCountryRow.bytes(Int64(basemap.count))
            let state = countries.rowState(of: newer)
            expect(state, is: .update, saying: "Update available · \(size)")
            guard case let .update(build, _) = state else { return }
            #expect(build == newer, "its button starts the build on offer")

            countries.download(newer)
            #expect(kind(of: countries.rowState(of: newer)) == .downloading)
            countries.downloads["SI"]?.set(.failed(.connection))
            #expect(kind(of: countries.rowState(of: newer)) == .failed)
        }
    }
}

// swiftlint:enable no_magic_numbers
