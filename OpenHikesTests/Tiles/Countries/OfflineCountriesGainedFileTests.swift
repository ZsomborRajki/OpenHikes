//
//  OfflineCountriesGainedFileTests.swift
//  OpenHikesTests
//
//  A file every download takes that a build gained after an area of it was
//  down: the area brings it, and only it, the next time the list is read. The
//  hiker did not ask for it, so where it cannot come now, or a launch finds it
//  lost, no row says that anything failed.
//  The heights are a switch's, so an area down only offers them
//  (`OfflineCountriesElevationTests`).
//

import Foundation
@testable import OpenHikes
import Testing

@MainActor
@Suite("Offline countries: a file the build gained")
struct OfflineCountriesGainedFileTests {
    private let basemap = OfflineCountryFixture.archive(
        [VectorTileAddress(z: 14, x: 8852, y: 5824): Data("z14".utf8)],
        maximumZoom: 14
    )
    private let detail = OfflineCountryFixture.archive(
        [VectorTileAddress(z: 15, x: 17_704, y: 11_649): Data("z15".utf8)],
        maximumZoom: 15,
        minimumZoom: 15
    )

    /// Every set of squares but the heights, so one added later has to be
    /// brought too. *Extra Detail* is off, with zoom 15 on the list.
    @Test(
        "an area down before its build listed a set's squares brings them, and only them, at the next read of the list",
        arguments: OfflineCountryFixture.squareRoles.filter { $0 != .elevation }
    )
    func gainedByABuildAlreadyDown(_ role: OfflineCountryManifest.Role) async throws {
        let set = try #require(OfflineCountryFixture.squares(of: role))
        let square = OfflineCountryFixture.squareName(in: set, at: 46.05, 14.51)
        let bytes = Data("a square".utf8)
        let squares = OfflineCountryFixture.squareFile(of: set, named: square, holding: bytes)
        let mapOnly = OfflineCountryFixture.country(bytes: basemap, detail: detail)
        var withSquares = mapOnly
        withSquares.files.append(
            OfflineCountryFixture.file(role, name: "SI-\(role.rawValue)-\(mapOnly.build).pmtiles", bytes: squares)
        )
        try await OfflineCountryFixture.withDirectory { directory in
            let harness = await OfflineCountryHarness.make(in: directory, offering: [mapOnly])
            harness.countries.setIncludesDetail(false)
            harness.countries.download(mapOnly)
            try harness.land([.basemap: basemap])
            await settleDelegateHop(until: "the area is down") {
                harness.countries.isInstalled("SI") && harness.countries.downloads["SI"] == nil
            }
            let asked = harness.downloader.requests.count

            harness.server.serve(OfflineCountryFixture.manifest([withSquares]))
            await harness.countries.refreshList()

            #expect(harness.downloader.requests.dropFirst(asked).map(\.key.role) == [role])
            #expect(harness.countries.isDrawn("SI"), "the map is drawn while they come")
            try harness.land([role: squares])
            await settleDelegateHop(until: "the area has its squares") {
                harness.countries.downloads["SI"] == nil
                    && harness.archives.squares(named: [square], of: set) == [square: bytes]
            }

            #expect(harness.countries.installed["SI"]?.files.map(\.role) == [.basemap, role])
            #expect(harness.countries.installed["SI"]?.hasDetail == false)
            #expect(try harness.store.indexedRecords().first?.country == withSquares)
            #expect(withSquares.files(with: .elevation).allSatisfy(harness.fileExists))
            #expect(harness.countries.addition(to: "SI") == nil, "nothing is left to offer")
        }
    }

    // MARK: - What nobody asked for

    private typealias Role = OfflineCountryManifest.Role

    /// What the device allows, which a test changes between reads of the list.
    @MainActor
    private final class Conditions {
        var decision = TileNetworkDecision.allowed
        var freeBytes: Int64 = 1 << 40
    }

    nonisolated enum Refusal: CaseIterable {
        case lowPowerMode
        case heat
        case noRoom
    }

    private let trails = OfflineCountryFixture.squareFile(
        of: .trails,
        named: OfflineCountryFixture.squareName(in: .trails, at: 46.05, 14.51),
        holding: Data("hikes".utf8)
    )
    private let places = OfflineCountryFixture.squareFile(
        of: .places,
        named: OfflineCountryFixture.squareName(in: .places, at: 46.05, 14.51),
        holding: Data("huts".utf8)
    )
    /// The area as its build lists it now, with the two sets of squares it
    /// gained, and zoom 15 to offer.
    private var gained: OfflineCountryManifest.Country {
        OfflineCountryFixture.country(bytes: basemap, detail: detail, trails: trails, places: places)
    }

    /// Launches on a device that has the area from before its build gained the
    /// two files. `waiting` were coming down when the app was force-quit, and of
    /// them `landed` had.
    private func relaunch(
        in directory: URL,
        offering offered: OfflineCountryManifest.Country,
        waiting: [Role] = [.trails, .places],
        landed: [Role] = [],
        basemapIsThere: Bool = true,
        under conditions: Conditions = Conditions()
    ) async throws -> OfflineCountryHarness {
        let store = OfflineCountryStore(directory: directory)
        try store.prepare()
        let mapOnly = OfflineCountryFixture.country(bytes: basemap, detail: detail)
        if basemapIsThere { try basemap.write(to: store.fileURL(for: #require(mapOnly.files.first))) }
        try store.write(installed: [OfflineCountryStore.Record(country: mapOnly, installedAt: .now)])
        try store.cache(OfflineCountryFixture.manifest([offered]))
        if !waiting.isEmpty {
            try store.write(pending: [OfflineCountryStore.Pending(country: gained, roles: waiting)])
        }
        for file in gained.files where landed.contains(file.role) {
            try (file.role == .trails ? trails : places).write(to: store.stagedURL(for: file))
        }
        return await OfflineCountryHarness.make(
            in: directory,
            offering: [offered],
            networkDecision: { conditions.decision },
            freeSpace: { conditions.freeBytes }
        )
    }

    @Test(
        "a device that refuses the files leaves the row as it was, and the next read of the list asks again",
        arguments: Refusal.allCases,
        [false, true]
    )
    func refused(_ refusal: Refusal, afterLosingThem wereLost: Bool) async throws {
        let conditions = Conditions()
        switch refusal {
        case .lowPowerMode: conditions.decision = .denied("low-power-mode")
        case .heat: conditions.decision = .denied("thermal")
        case .noRoom: conditions.freeBytes = OfflineCountries.spareBytes
        }
        try await OfflineCountryFixture.withDirectory { directory in
            let harness = try await relaunch(
                in: directory,
                offering: gained,
                waiting: wereLost ? [.trails, .places] : [],
                landed: wereLost ? [.trails] : [],
                under: conditions
            )

            #expect(harness.countries.downloads.isEmpty)
            #expect(harness.countries.rowState(of: gained).isDownloaded)
            #expect(harness.countries.addition(to: "SI")?.extras == .detail, "the offers stay on the row")
            #expect(harness.downloader.requests.isEmpty)
            #expect(harness.store.pending().isEmpty)

            conditions.decision = .allowed
            conditions.freeBytes = 1 << 40
            await harness.countries.refreshList()
            #expect(harness.downloader.requests.map(\.key.role) == [.trails, .places])
        }
    }

    @Test(
        "files a launch finds lost are asked for again, without the one that had landed",
        arguments: [[], [Role.trails], [.places]]
    )
    func lost(landed: [OfflineCountryManifest.Role]) async throws {
        try await OfflineCountryFixture.withDirectory { directory in
            let harness = try await relaunch(in: directory, offering: gained, landed: landed)
            let owed = [Role.trails, .places].filter { !landed.contains($0) }

            #expect(harness.countries.downloads["SI"]?.phase == .downloading)
            #expect(harness.downloader.requests.map(\.key.role) == owed)
            for role in owed { try harness.downloader.land(role, as: role == .trails ? trails : places) }
            await settleDelegateHop(until: "the area has both") { harness.countries.downloads.isEmpty }

            #expect(harness.countries.installed["SI"]?.files.map(\.role) == [.basemap, .trails, .places])
            #expect(gained.files(with: []).allSatisfy(harness.fileExists))
        }
    }

    /// The server deletes the files of a build it has moved past.
    @Test("lost files of a build the server has moved past are dropped, and the row offers the update")
    func lostWithAnUpdate() async throws {
        let newer = OfflineCountryFixture.country(bytes: basemap, build: "20261220", trails: trails, places: places)
        try await OfflineCountryFixture.withDirectory { directory in
            let harness = try await relaunch(in: directory, offering: newer, landed: [.trails])

            #expect(harness.countries.downloads.isEmpty)
            #expect(harness.countries.update(for: "SI") == newer)
            #expect(harness.downloader.requests.isEmpty)
            #expect(harness.store.pending().isEmpty)
        }
    }

    @Test("lost files of an area whose map will not open come after its Try Again")
    func lostWithADamagedMap() async throws {
        try await OfflineCountryFixture.withDirectory { directory in
            let harness = try await relaunch(in: directory, offering: gained, basemapIsThere: false)

            #expect(harness.countries.downloads.isEmpty)
            #expect(harness.downloader.requests.isEmpty)
            harness.countries.repair("SI")
            #expect(harness.downloader.requests.map(\.key.role) == [.basemap])
            try harness.downloader.land(.basemap, as: basemap)
            await settleDelegateHop(until: "the lost files are asked for") { harness.downloader.requests.count == 3 }
            #expect(harness.downloader.requests.dropFirst().map(\.key.role) == [.trails, .places])
        }
    }
}

private extension OfflineCountryRowState {
    var isDownloaded: Bool {
        if case .downloaded = self { return true }
        return false
    }
}
