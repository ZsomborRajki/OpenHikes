//
//  OfflineCountriesUnaskedFailureTests.swift
//  OpenHikesTests
//
//  A file an area already down brings by itself, which starts and then fails.
//  The area's row goes on saying that it is downloaded, what came down is kept,
//  and the file is asked for again at the next read of the list, unless what
//  came is not the file the list describes.
//

import Foundation
@testable import OpenHikes
import Testing

@MainActor
@Suite("Offline countries: a file nobody asked for that fails")
struct OfflineCountriesUnaskedFailureTests {
    private typealias Role = OfflineCountryManifest.Role

    private let basemap = OfflineCountryFixture.archive(
        [VectorTileAddress(z: 14, x: 8852, y: 5824): Data("z14".utf8)],
        maximumZoom: 14
    )
    private let detail = Data("z15".utf8)
    private let trails = Data("hikes".utf8)
    private let places = Data("huts".utf8)
    private let partial = Data("partial".utf8)

    /// The area as its build lists it now: with the two files it gained, and
    /// zoom 15 for the row to offer.
    private var gained: OfflineCountryManifest.Country {
        OfflineCountryFixture.country(bytes: basemap, detail: detail, trails: trails, places: places)
    }

    /// Puts the area on the device from before its build gained the two files,
    /// and launches, which asks for them.
    private func launch(in directory: URL) async throws -> OfflineCountryHarness {
        let store = OfflineCountryStore(directory: directory)
        try store.prepare()
        let mapOnly = OfflineCountryFixture.country(bytes: basemap, detail: detail)
        try basemap.write(to: store.fileURL(for: try #require(mapOnly.files.first)))
        try store.write(installed: [OfflineCountryStore.Record(country: mapOnly, installedAt: .now)])
        try store.cache(OfflineCountryFixture.manifest([gained]))
        let harness = await OfflineCountryHarness.make(in: directory, offering: [gained])
        #expect(harness.downloader.requests.map(\.key.role) == [.trails, .places], "precondition: both are asked for")
        return harness
    }

    private func expectDownloaded(
        _ harness: OfflineCountryHarness,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        #expect(harness.countries.downloads.isEmpty, sourceLocation: sourceLocation)
        #expect(harness.countries.addition(to: "SI")?.extras == .detail, sourceLocation: sourceLocation)
        guard case .downloaded = harness.countries.rowState(of: gained) else {
            Issue.record("the row says something else than that the area is downloaded", sourceLocation: sourceLocation)
            return
        }
    }

    @Test("one that fails after the other landed leaves the row, and is carried on at the next read of the list")
    func failsLast() async throws {
        try await OfflineCountryFixture.withDirectory { directory in
            let harness = try await launch(in: directory)
            try harness.downloader.land(.places, as: places)
            harness.downloader.fail(.trails, resumeData: partial)

            expectDownloaded(harness)
            #expect(gained.files.filter(harness.store.isStaged).map(\.role) == [.places], "what landed is kept")
            #expect(harness.store.pending().map(\.roles) == [[.trails, .places]], "and its entry, for the next launch")
            #expect(harness.downloader.requests.count == 2, "a failing server is not asked in a loop")

            await harness.countries.refreshList()
            #expect(harness.downloader.requests.dropFirst(2).map(\.key.role) == [.trails])
            #expect(harness.downloader.requests.last?.resumeData == partial)
            try harness.downloader.land(.trails, as: trails)
            await settleDelegateHop(until: "the area has both") { harness.countries.downloads.isEmpty }
            #expect(harness.countries.installed["SI"]?.files.map(\.role) == [.basemap, .trails, .places])
        }
    }

    @Test("one that fails first leaves the other coming down, in a row with no failure")
    func failsFirst() async throws {
        try await OfflineCountryFixture.withDirectory { directory in
            let harness = try await launch(in: directory)
            harness.downloader.fail(.trails, resumeData: partial)

            #expect(harness.countries.downloads["SI"]?.phase == .downloading)
            #expect(harness.downloader.requests.count == 2)
            try harness.downloader.land(.places, as: places)
            #expect(harness.downloader.requests.dropFirst(2).map(\.key.role) == [.trails], "asked for once it is alone")
            #expect(harness.downloader.requests.last?.resumeData == partial)

            harness.downloader.fail(.trails, resumeData: nil)
            expectDownloaded(harness)
            #expect(harness.downloader.requests.count == 3)
        }
    }

    @Test("both failing leaves the row as it was")
    func bothFail() async throws {
        try await OfflineCountryFixture.withDirectory { directory in
            let harness = try await launch(in: directory)
            harness.downloader.fail(.trails, resumeData: nil)
            harness.downloader.fail(.places, resumeData: nil)

            expectDownloaded(harness)
            await harness.countries.refreshList()
            #expect(harness.downloader.requests.dropFirst(2).map(\.key.role) == [.trails, .places])
        }
    }

    @Test("a wrong file leaves the row, and does not come down again in this launch unless the hiker asks")
    func wrongFile() async throws {
        try await OfflineCountryFixture.withDirectory { directory in
            let harness = try await launch(in: directory)
            try harness.downloader.land(.places, as: places)
            try harness.downloader.land(.trails, as: Data("hikez".utf8))
            await settleDelegateHop(until: "the files have been checked") { harness.countries.downloads.isEmpty }

            expectDownloaded(harness)
            #expect(gained.files.filter(harness.store.isStaged).map(\.role) == [.places])
            await harness.countries.refreshList()
            #expect(harness.downloader.requests.count == 2)
            #expect(try harness.store.indexedRecords().first?.files.map(\.role) == [.basemap])

            harness.countries.extend("SI")
            #expect(harness.downloader.requests.dropFirst(2).map(\.key.role) == [.trails, .detail])
            harness.downloader.fail(.detail, resumeData: nil)
            #expect(harness.countries.downloads["SI"]?.hasFailed == true, "what the hiker asked for says so")
        }
    }

    @Test("files that cannot be moved into place leave the row, and wait in staging for the next read of the list")
    func refusedInstall() async throws {
        try await OfflineCountryFixture.withDirectory { directory in
            let harness = try await launch(in: directory)
            let index = directory.appending(path: "index.json")
            let kept = try Data(contentsOf: index)
            try FileManager.default.removeItem(at: index)
            try FileManager.default.createDirectory(at: index, withIntermediateDirectories: false)
            try harness.land([.trails: trails, .places: places])
            await settleDelegateHop(until: "the install was refused") { harness.countries.downloads.isEmpty }

            expectDownloaded(harness)
            #expect(gained.files.filter(harness.store.isStaged).map(\.role) == [.trails, .places])
            try FileManager.default.removeItem(at: index)
            try kept.write(to: index)
            await harness.countries.refreshList()
            await settleDelegateHop(until: "the area has both") {
                harness.countries.installed["SI"]?.files.map(\.role) == [.basemap, .trails, .places]
            }
            #expect(harness.downloader.requests.count == 2, "nothing comes down twice")
        }
    }
}
