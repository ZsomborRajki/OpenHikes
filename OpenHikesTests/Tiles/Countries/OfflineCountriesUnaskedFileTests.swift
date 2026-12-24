//
//  OfflineCountriesUnaskedFileTests.swift
//  OpenHikesTests
//
//  The files an area already down brings by itself, because its build gained
//  them. The hiker did not ask for them, so where they cannot come now, or a
//  launch finds them lost, the area's row says nothing of it and they are asked
//  for later.
//

import Foundation
@testable import OpenHikes
import Testing

@MainActor
@Suite("Offline countries: files nobody asked for")
struct OfflineCountriesUnaskedFileTests {
    private typealias Role = OfflineCountryManifest.Role

    /// What the device allows, which a test changes between reads of the list.
    @MainActor
    private final class Conditions {
        var decision = TileNetworkDecision.allowed
        var freeBytes: Int64 = 1 << 40
        /// Called as a download asks how much is free, right before it starts.
        var onStart: () -> Void = { /* most tests do not look */ }
    }

    nonisolated enum Refusal: CaseIterable {
        case lowPowerMode
        case heat
        case noRoom
        /// The list of downloads under way can be read and not written.
        case readOnlyList
    }

    private let basemap = OfflineCountryFixture.archive(
        [VectorTileAddress(z: 14, x: 8852, y: 5824): Data("z14".utf8)],
        maximumZoom: 14
    )
    private let detail = OfflineCountryFixture.archive(
        [VectorTileAddress(z: 15, x: 17_704, y: 11_649): Data("z15".utf8)],
        maximumZoom: 15,
        minimumZoom: 15
    )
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

    /// The area as its build lists it now: with the two files it gained, and
    /// zoom 15 for the row to offer.
    private var gained: OfflineCountryManifest.Country {
        OfflineCountryFixture.country(bytes: basemap, detail: detail, trails: trails, places: places)
    }

    /// The same build as its list had it when the area came down.
    private var mapOnly: OfflineCountryManifest.Country {
        OfflineCountryFixture.country(bytes: basemap, detail: detail)
    }

    private func key(_ role: Role) -> OfflineCountryDownloadKey {
        OfflineCountryDownloadKey(country: "SI", build: gained.build, role: role)
    }

    /// Puts the area on the device from before its build gained the two files.
    private func install(in directory: URL, holdingItsMap: Bool = true) throws -> OfflineCountryStore {
        let store = OfflineCountryStore(directory: directory)
        try store.prepare()
        if holdingItsMap { try basemap.write(to: store.fileURL(for: #require(mapOnly.files.first))) }
        try store.write(installed: [OfflineCountryStore.Record(country: mapOnly, installedAt: .now)])
        try store.cache(OfflineCountryFixture.manifest([gained]))
        return store
    }

    /// Leaves both files on the list of downloads under way, as a force-quit
    /// does, with `landed` of them staged.
    private func interrupt(_ store: OfflineCountryStore, landed: [Role] = []) throws {
        try store.write(pending: [OfflineCountryStore.Pending(country: gained, roles: [.trails, .places])])
        for file in gained.files where landed.contains(file.role) {
            try (file.role == .trails ? trails : places).write(to: store.stagedURL(for: file))
        }
    }

    private func launch(
        in directory: URL,
        offering offered: [OfflineCountryManifest.Country],
        stillRunning: [OfflineCountryDownloadKey: Int64] = [:],
        under conditions: Conditions = Conditions()
    ) async -> OfflineCountryHarness {
        await OfflineCountryHarness.make(
            in: directory,
            offering: offered,
            stillRunning: stillRunning,
            networkDecision: { conditions.decision },
            freeSpace: {
                conditions.onStart()
                return conditions.freeBytes
            }
        )
    }

    private static func setWritable(_ isWritable: Bool, _ directory: URL) throws {
        let readOnly = 0o555
        let readWrite = 0o755
        try FileManager.default.setAttributes(
            [.posixPermissions: isWritable ? readWrite : readOnly],
            ofItemAtPath: directory.path
        )
    }

    @Test(
        "a refusal leaves the row as it was, and the next read of the list asks for what is missing",
        arguments: Refusal.allCases,
        [false, true]
    )
    func refused(_ refusal: Refusal, afterAForceQuit: Bool) async throws {
        try await OfflineCountryFixture.withDirectory { directory in
            let store = try install(in: directory)
            if afterAForceQuit { try interrupt(store, landed: [.trails]) }
            let conditions = Conditions()
            switch refusal {
            case .lowPowerMode: conditions.decision = .denied("low-power-mode")
            case .heat: conditions.decision = .denied("thermal")
            case .noRoom: conditions.freeBytes = OfflineCountries.spareBytes
            case .readOnlyList: try Self.setWritable(false, directory)
            }
            defer { try? Self.setWritable(true, directory) }
            let harness = await launch(in: directory, offering: [gained], under: conditions)

            #expect(harness.countries.downloads.isEmpty)
            guard case .downloaded = harness.countries.rowState(of: gained) else {
                Issue.record("the row says something else than that the area is downloaded")
                return
            }
            #expect(harness.countries.addition(to: "SI")?.extras == .detail, "the offers stay on the row")
            #expect(harness.downloader.requests.isEmpty)

            conditions.decision = .allowed
            conditions.freeBytes = 1 << 40
            try Self.setWritable(true, directory)
            await harness.countries.refreshList()
            #expect(harness.downloader.requests.map(\.key.role) == (afterAForceQuit ? [.places] : [.trails, .places]))
        }
    }

    @Test(
        "files a launch finds lost are asked for again, without the one that had landed",
        arguments: [[], [Role.trails], [.places]]
    )
    func lost(landed: [OfflineCountryManifest.Role]) async throws {
        try await OfflineCountryFixture.withDirectory { directory in
            try interrupt(install(in: directory), landed: landed)
            let harness = await launch(in: directory, offering: [gained])
            let owed = [Role.trails, .places].filter { !landed.contains($0) }

            #expect(harness.countries.downloads["SI"]?.phase == .downloading)
            #expect(harness.downloader.requests.map(\.key.role) == owed)
            for role in owed { try harness.downloader.land(role, as: role == .trails ? trails : places) }
            await settleDelegateHop(until: "the area has both") { harness.countries.downloads.isEmpty }

            #expect(harness.countries.installed["SI"]?.files.map(\.role) == [.basemap, .trails, .places])
            #expect(gained.files(with: []).allSatisfy(harness.fileExists))
        }
    }

    @Test("a transfer still out runs on, and the lost file beside it is asked for once it lands and the device allows")
    func lostBesideOneStillRunning() async throws {
        try await OfflineCountryFixture.withDirectory { directory in
            try interrupt(install(in: directory))
            let conditions = Conditions()
            conditions.decision = .denied("low-power-mode")
            let harness = await launch(
                in: directory,
                offering: [gained],
                stillRunning: [key(.trails): 1],
                under: conditions
            )
            #expect(harness.countries.downloads["SI"]?.phase == .downloading)

            // The session's own task, which an earlier launch started.
            try harness.downloader.land(OfflineCountryTransfer(key: key(.trails), task: 77), as: trails)
            #expect(harness.countries.downloads.isEmpty, "refused, with no row to say so")
            #expect(harness.downloader.requests.isEmpty)

            conditions.decision = .allowed
            await harness.countries.refreshList()
            #expect(harness.downloader.requests.map(\.key.role) == [.places])
            try harness.downloader.land(.places, as: places)
            await settleDelegateHop(until: "the area has both") { harness.countries.downloads.isEmpty }
            #expect(harness.countries.installed["SI"]?.files.map(\.role) == [.basemap, .trails, .places])
        }
    }

    @Test("the list that names the files is kept before they are asked for, for the next launch to go by")
    func listIsKeptFirst() async throws {
        try await OfflineCountryFixture.withDirectory { directory in
            let store = try install(in: directory)
            try store.cache(OfflineCountryFixture.manifest([mapOnly]))
            let conditions = Conditions()
            var kept: [[OfflineCountryManifest.Country]] = []
            conditions.onStart = { kept.append(store.cachedManifest()?.readableCountries ?? []) }
            _ = await launch(in: directory, offering: [gained], under: conditions)

            #expect(kept == [[gained]])
        }
    }

    /// Installed while the sweep runs, a file would be deleted as one the
    /// index it read before does not name.
    @Test("a lost file is asked for only once the launch has swept")
    func askedForAfterTheSweep() async throws {
        try await OfflineCountryFixture.withDirectory { directory in
            try interrupt(install(in: directory))
            let unowned = directory.appending(path: "XX-20260101.pmtiles")
            try basemap.write(to: unowned)
            let conditions = Conditions()
            var wasSwept: [Bool] = []
            conditions.onStart = { wasSwept.append(!FileManager.default.fileExists(atPath: unowned.path)) }
            _ = await launch(in: directory, offering: [gained], under: conditions)

            #expect(wasSwept == [true])
        }
    }

    @Test("lost files leave the room that another area's transfer still needs")
    func roomForAnotherArea() async throws {
        let austria = OfflineCountryFixture.northernCountry(bytes: basemap)
        try await OfflineCountryFixture.withDirectory { directory in
            let store = try install(in: directory)
            try interrupt(store)
            try store.write(pending: store.pending() + [
                OfflineCountryStore.Pending(country: austria, roles: [.basemap]),
            ])
            let conditions = Conditions()
            conditions.freeBytes = Int64(trails.count + places.count) + OfflineCountries.spareBytes
            let running = OfflineCountryDownloadKey(country: "AT", build: austria.build, role: .basemap)
            let harness = await launch(
                in: directory,
                offering: [gained, austria],
                stillRunning: [running: 1],
                under: conditions
            )

            #expect(harness.countries.downloads["AT"]?.phase == .downloading)
            #expect(harness.countries.downloads["SI"] == nil)
            #expect(harness.downloader.requests.isEmpty)
        }
    }

    /// The server deletes the files of a build it has moved past.
    @Test("lost files of a build the server has moved past are dropped, and the row offers the update")
    func lostWithAnUpdate() async throws {
        let newer = OfflineCountryFixture.country(bytes: basemap, build: "20261220", trails: trails, places: places)
        try await OfflineCountryFixture.withDirectory { directory in
            let store = try install(in: directory)
            try interrupt(store, landed: [.trails])
            try store.cache(OfflineCountryFixture.manifest([newer]))
            let harness = await launch(in: directory, offering: [newer])

            #expect(harness.countries.downloads.isEmpty)
            #expect(harness.countries.update(for: "SI") == newer)
            #expect(harness.downloader.requests.isEmpty)
            #expect(store.pending().isEmpty)
            #expect(!gained.files.contains(where: store.isStaged))
        }
    }

    @Test("files left staged go once a read of the list shows that the server has moved past their build")
    func updateListedLater() async throws {
        let newer = OfflineCountryFixture.country(bytes: basemap, build: "20261220", trails: trails, places: places)
        try await OfflineCountryFixture.withDirectory { directory in
            let store = try install(in: directory)
            try interrupt(store, landed: [.trails])
            let conditions = Conditions()
            conditions.decision = .denied("low-power-mode")
            let harness = await launch(in: directory, offering: [gained], under: conditions)
            #expect(gained.files.contains(where: store.isStaged), "kept while the build is offered")

            harness.server.serve(OfflineCountryFixture.manifest([newer]))
            await harness.countries.refreshList()

            #expect(harness.countries.update(for: "SI") == newer)
            #expect(store.pending().isEmpty)
            #expect(!gained.files.contains(where: store.isStaged))
        }
    }

    @Test("lost files of an area whose map will not open come after its Try Again")
    func lostWithADamagedMap() async throws {
        try await OfflineCountryFixture.withDirectory { directory in
            try interrupt(install(in: directory, holdingItsMap: false))
            let harness = await launch(in: directory, offering: [gained])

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
