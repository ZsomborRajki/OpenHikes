//
//  OfflineCountryInstalledBuildTests.swift
//  OpenHikesTests
//
//  What an installed build left on the device, found after an update: its
//  lists and its file names are written out here as that build wrote them,
//  never through the code that names them now.
//

import CryptoKit
import Foundation
@testable import OpenHikes
import Testing

@MainActor
@Suite("Offline countries: what an installed build left")
struct OfflineCountryInstalledBuildTests {
    private struct Left {
        let role: String
        let name: String
    }

    private let archive = OfflineCountryFixture.archive(
        [VectorTileAddress(z: 0, x: 0, y: 0): Data("world".utf8)],
        maximumZoom: 0
    )

    private func files(of area: String) -> [Left] {
        [
            Left(role: "basemap", name: "\(area)-20261201.pmtiles"),
            Left(role: "extras", name: "\(area)-extras-20261201.pmtiles"),
            Left(role: "detail", name: "\(area)-detail-20261201.pmtiles"),
            Left(role: "detail-extras", name: "\(area)-detail-extras-20261201.pmtiles"),
            Left(role: "trails", name: "\(area)-trails-20261201.pmtiles"),
            Left(role: "elevation", name: "\(area)-elevation-20261201.pmtiles"),
            Left(role: "routing", name: "\(area)-routing-20261201.pmtiles"),
            Left(role: "places", name: "\(area)-places-20261201.pmtiles"),
        ]
    }

    /// An area as that build's lists hold it, every file of it `archive`.
    private func entry(_ area: String, files: [Left]) -> String {
        let sha256 = SHA256.hash(data: archive).map { String(format: "%02x", $0) }.joined()
        let listed = files.map { file in
            """
            {"role": "\(file.role)", "path": "countries/\(file.name)", "bytes": \(archive.count),
            "sha256": "\(sha256)", "minimumZoom": 0, "maximumZoom": 14}
            """
        }
        let group = area.contains("-") ? "\"group\": \"\(area.prefix(2))\", " : ""
        return """
        {"id": "\(area)", \(group)"names": {}, "build": "20261201", "schema": 4, "extrasGeneration": 2,
        "bounds": {"west": 13.3, "south": 45.4, "east": 16.6, "north": 46.9},
        "outline": [[[13.3, 45.4], [16.6, 45.4], [16.6, 46.9], [13.3, 45.4]]],
        "files": [\(listed.joined(separator: ", "))]}
        """
    }

    private func pendingList(_ area: String) -> Data {
        let left = files(of: area)
        let roles = left.map { "\"\($0.role)\"" }.joined(separator: ", ")
        return Data("[{\"country\": \(entry(area, files: left)), \"roles\": [\(roles)]}]".utf8)
    }

    private func index(_ area: String, files: [Left]) -> Data {
        Data(
            """
            [{"country": \(entry(area, files: files)), "installedAt": 0, "hasDetail": true, "hasElevation": true}]
            """.utf8
        )
    }

    private func launch(
        _ store: OfflineCountryStore,
        downloader: StubCountryDownloader? = nil,
        offering offered: OfflineCountryManifest? = nil
    ) async -> OfflineCountries {
        let countries = OfflineCountries(
            store: store,
            server: StubCountryServer(offered),
            downloader: downloader ?? StubCountryDownloader(stagingIn: store),
            archives: OfflineCountryArchives(),
            freeSpace: { 1 << 40 }
        )
        await countries.start()
        return countries
    }

    private func exists(_ name: String, in directory: URL) -> Bool {
        FileManager.default.fileExists(atPath: directory.appending(path: name).path)
    }

    @Test("every file it staged is installed at the next launch", arguments: ["AT", "US-CA"])
    func stagedFiles(area: String) async throws {
        try await OfflineCountryFixture.withDirectory { directory in
            let store = OfflineCountryStore(directory: directory)
            try store.prepare()
            try pendingList(area).write(to: directory.appending(path: "pending.json"))
            for file in files(of: area) {
                try archive.write(to: directory.appending(path: "Staging/\(file.name)"))
            }

            let countries = await launch(store)

            #expect(countries.isInstalled(area))
            #expect(store.pending().isEmpty)
            for file in files(of: area) { #expect(exists(file.name, in: directory), "\(file.name)") }
        }
    }

    /// The session gives a relaunch its tasks with the labels the earlier
    /// build wrote on them, and nothing else.
    @Test("every file it had in flight is installed once it lands", arguments: ["AT", "US-CA"])
    func filesInFlight(area: String) async throws {
        try await OfflineCountryFixture.withDirectory { directory in
            let store = OfflineCountryStore(directory: directory)
            try store.prepare()
            try pendingList(area).write(to: directory.appending(path: "pending.json"))
            let keys = try files(of: area).map { file in
                try #require(OfflineCountryDownloadKey(taskDescription: "\(area) 20261201 \(file.role)"))
            }
            let downloader = StubCountryDownloader(stagingIn: store)
            downloader.stillRunning = Dictionary(uniqueKeysWithValues: keys.map { ($0, 1) })
            let countries = await launch(store, downloader: downloader)
            #expect(countries.downloads[area]?.phase == .downloading)

            for (task, key) in keys.enumerated() {
                try downloader.land(OfflineCountryTransfer(key: key, task: task), as: archive)
            }
            await settleDelegateHop(until: "the area is installed") { countries.isInstalled(area) }

            #expect(downloader.requests.isEmpty, "nothing is asked for again")
            for file in files(of: area) { #expect(exists(file.name, in: directory), "\(file.name)") }
        }
    }

    @Test("every file its index names is still its area's, and outlives the sweep", arguments: ["AT", "US-CA"])
    func indexedFiles(area: String) async throws {
        try await OfflineCountryFixture.withDirectory { directory in
            let store = OfflineCountryStore(directory: directory)
            try store.prepare()
            try index(area, files: files(of: area)).write(to: directory.appending(path: "index.json"))
            for file in files(of: area) { try archive.write(to: directory.appending(path: file.name)) }

            let countries = await launch(store)

            #expect(countries.installed[area]?.files.count == files(of: area).count)
            #expect(countries.unopenable.isEmpty)
            for file in files(of: area) { #expect(exists(file.name, in: directory), "\(file.name)") }
        }
    }

    /// The server's list is held to the names; the index is what owns the
    /// files on the device, and one it left out would be swept.
    @Test("an area whose names do not follow the rule is left off the list, and kept by the index")
    func otherNames() async throws {
        try await OfflineCountryFixture.withDirectory { directory in
            let store = OfflineCountryStore(directory: directory)
            try store.prepare()
            let other = [Left(role: "basemap", name: "AT-extras-20261117.pmtiles")]
            try index("AT", files: other).write(to: directory.appending(path: "index.json"))
            try archive.write(to: directory.appending(path: other[0].name))
            let listed = Data("{\"version\": 1, \"countries\": [\(entry("AT", files: other))]}".utf8)

            let countries = await launch(store, offering: try OfflineCountryManifest.catalog(from: listed))
            await countries.refreshList()

            #expect(countries.offered.isEmpty)
            #expect(countries.isInstalled("AT"))
            #expect(countries.unopenable.isEmpty)
            #expect(exists(other[0].name, in: directory))
        }
    }
}
