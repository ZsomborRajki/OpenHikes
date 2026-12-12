//
//  OfflineCountriesLaunchOpeningTests.swift
//  OpenHikesTests
//
//  What a reader that runs at launch and reads once waits for: the launch's
//  opening of the downloaded areas, a while at most. Until the archives open
//  they hold nothing, and a recording the launch's recovery saved before
//  then read its trail graph as if nothing were downloaded.
//

import Foundation
@testable import OpenHikes
import Testing

@MainActor
@Suite("Offline countries: the launch's opening", .timeLimit(.minutes(1)))
struct OfflineCountriesLaunchOpeningTests {
    private let basemap = OfflineCountryFixture.archive(
        [VectorTileAddress(z: 0, x: 0, y: 0): Data("world".utf8)],
        maximumZoom: 0
    )

    /// The next launch's countries over `directory`, once an area has come
    /// down into it, with archives of their own that hold nothing yet.
    private func nextLaunch(in directory: URL) async throws -> (OfflineCountries, OfflineCountryArchives) {
        let country = OfflineCountryFixture.country(bytes: basemap)
        let harness = await OfflineCountryHarness.make(in: directory, offering: [country])
        harness.countries.download(country)
        try harness.land([.basemap: basemap])
        await settleDelegateHop(until: "the area is down") {
            harness.countries.isInstalled(country.id) && harness.countries.downloads[country.id] == nil
        }
        let archives = OfflineCountryArchives()
        let countries = OfflineCountries(
            store: OfflineCountryStore(directory: directory),
            server: StubCountryServer(nil),
            downloader: StubCountryDownloader(),
            archives: archives,
            freeSpace: { 1 << 40 }
        )
        return (countries, archives)
    }

    @Test("a reader waiting for the launch's opening goes on once the areas are open, and finds them")
    func waitsForTheOpening() async throws {
        try await OfflineCountryFixture.withDirectory { directory in
            let (countries, archives) = try await nextLaunch(in: directory)
            #expect(archives.isEmpty)
            let reader = Task {
                await countries.launchOpening(within: .seconds(60))
                return archives.isEmpty
            }

            await countries.start()

            #expect(await reader.value == false, "the reader went on with the area open")
        }
    }

    @Test("a reader after the launch's opening goes on at once")
    func afterTheOpening() async throws {
        try await OfflineCountryFixture.withDirectory { directory in
            let (countries, archives) = try await nextLaunch(in: directory)
            await countries.start()

            await countries.launchOpening(within: .seconds(3600))

            #expect(!archives.isEmpty)
        }
    }

    @Test("a reader goes on after its bound when the areas never open")
    func boundedWhenNothingOpens() async throws {
        try await OfflineCountryFixture.withDirectory { directory in
            let (countries, archives) = try await nextLaunch(in: directory)

            await countries.launchOpening(within: .milliseconds(10))

            #expect(archives.isEmpty, "nothing opened them, and the reader went on")
        }
    }

    @Test("a launch with no archives keeps no reader waiting")
    func noArchives() async {
        let countries = OfflineCountries(
            store: OfflineCountryStore(directory: FileManager.default.temporaryDirectory),
            server: nil,
            downloader: nil,
            archives: nil
        )

        await countries.launchOpening(within: .seconds(3600))
    }
}
