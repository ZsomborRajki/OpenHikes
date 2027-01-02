//
//  OfflineCountriesSweepTests.swift
//  OpenHikesTests
//
//  The launch's sweep goes by lists read before it ran, and a download can
//  finish while it runs. What that one installed is the area's.
//

import Foundation
@testable import OpenHikes
import Testing

@MainActor
@Suite("Offline countries: an install during the launch's sweep")
struct OfflineCountriesSweepTests {
    private let basemap = OfflineCountryFixture.archive(
        [VectorTileAddress(z: 0, x: 0, y: 0): Data("world".utf8)],
        maximumZoom: 0
    )

    /// An update, so what the sweep could delete is the only build left.
    @Test("an update installed once the sweep has its lists, and before it deletes, is kept")
    func installedWhileItRuns() async throws {
        try await OfflineCountryFixture.withDirectory { directory in
            let store = OfflineCountryStore(directory: directory)
            try store.prepare()
            let old = OfflineCountryFixture.country(bytes: basemap, build: "20261001")
            let new = OfflineCountryFixture.country(bytes: basemap, build: "20261117")
            let oldFile = try #require(old.files.first)
            let newFile = try #require(new.files.first)
            try basemap.write(to: store.fileURL(for: oldFile))
            try store.write(installed: [OfflineCountryStore.Record(country: old, installedAt: .now)])
            try store.write(pending: [OfflineCountryStore.Pending(country: new, roles: [.basemap])])
            let unowned = directory.appending(path: "XX-20260101.pmtiles")
            try basemap.write(to: unowned)
            let downloader = StubCountryDownloader(stagingIn: store)
            let key = OfflineCountryDownloadKey(country: "SI", build: new.build, role: .basemap)
            downloader.stillRunning = [key: 1]
            let gate = TestGate()
            let countries = OfflineCountries(
                store: store,
                server: StubCountryServer(nil),
                downloader: downloader,
                archives: OfflineCountryArchives(),
                freeSpace: { 1 << 40 },
                sweepsFiles: { swept, records, pending in
                    await gate.wait()
                    await OfflineCountries.sweep(swept, keeping: records, pending: pending)
                }
            )
            let launch = Task { await countries.start() }
            await settleDelegateHop(until: "the sweep has its lists") { gate.isHolding }

            // The session's own task, which an earlier launch started.
            try downloader.land(OfflineCountryTransfer(key: key, task: 77), as: basemap)
            await settleDelegateHop(until: "the update is installed") {
                countries.installed["SI"]?.country == new && countries.downloads.isEmpty
            }
            gate.open()
            await launch.value

            #expect(FileManager.default.fileExists(atPath: store.fileURL(for: newFile).path))
            #expect(!FileManager.default.fileExists(atPath: store.fileURL(for: oldFile).path))
            #expect(!FileManager.default.fileExists(atPath: unowned.path), "the sweep ran")
            #expect(try store.indexedRecords().map(\.country) == [new])
        }
    }
}
