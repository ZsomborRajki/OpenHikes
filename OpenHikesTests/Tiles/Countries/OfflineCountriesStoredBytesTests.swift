//
//  OfflineCountriesStoredBytesTests.swift
//  OpenHikesTests
//
//  What the downloaded countries take on the disk, which Settings adds into
//  what the app is said to keep. The index says what each file should be and
//  keeps an area whose file has gone or was cut short, so that it can be
//  repaired; added up, it counts archives that are not on the device. What
//  is shown is measured.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import Testing

@MainActor
@Suite("Offline countries: what they take on the disk")
struct OfflineCountriesStoredBytesTests {
    private let basemap = OfflineCountryFixture.archive(
        [VectorTileAddress(z: 0, x: 0, y: 0): Data("world".utf8)],
        maximumZoom: 0
    )
    private let extras = OfflineCountryFixture.archive(
        [VectorTileAddress(z: 0, x: 0, y: 0): Data("extras".utf8)],
        maximumZoom: 0
    )

    /// Slovenia's basemap and extras on the device as `files` has them,
    /// named by the index, and the model started over them.
    private func launch(
        in directory: URL,
        writing files: [OfflineCountryManifest.Role: Data]
    ) async throws -> OfflineCountryHarness {
        let store = OfflineCountryStore(directory: directory)
        try store.prepare()
        let country = OfflineCountryFixture.country(bytes: basemap, extras: extras)
        for file in country.files {
            try files[file.role]?.write(to: store.fileURL(for: file))
        }
        try store.write(installed: [OfflineCountryStore.Record(country: country, installedAt: .now)])
        return await OfflineCountryHarness.make(in: directory, offering: [country])
    }

    @Test("with every file there, what the areas take is what the index says they are")
    func everyFileThere() async throws {
        try await OfflineCountryFixture.withDirectory { directory in
            let harness = try await launch(in: directory, writing: [.basemap: basemap, .extras: extras])
            let stored = await harness.countries.storedByteCount()
            #expect(stored == Int64(basemap.count + extras.count))
            #expect(stored == harness.countries.installedByteCount)
        }
    }

    /// The review of #1698's case, on `OfflineCountriesUnopenableTests`'
    /// own fixture: the index still names the basemap, and the disk does
    /// not hold it.
    @Test("an area whose basemap has gone takes only what is left of it, though the index still counts it whole")
    func basemapGone() async throws {
        try await OfflineCountryFixture.withDirectory { directory in
            let harness = try await launch(in: directory, writing: [.extras: extras])
            #expect(harness.countries.isInstalled("SI"), "the index keeps the area, to repair it")
            #expect(harness.countries.installedByteCount == Int64(basemap.count + extras.count))
            let stored = await harness.countries.storedByteCount()
            #expect(stored == Int64(extras.count))
        }
    }

    @Test("a basemap cut short takes the bytes it was cut to")
    func basemapCutShort() async throws {
        try await OfflineCountryFixture.withDirectory { directory in
            let harness = try await launch(in: directory, writing: [.basemap: basemap.prefix(16), .extras: extras])
            let stored = await harness.countries.storedByteCount()
            #expect(stored == Int64(16 + extras.count))
        }
    }

    @Test("with nothing downloaded the areas take nothing")
    func nothingDownloaded() async throws {
        try await OfflineCountryFixture.withDirectory { directory in
            let harness = await OfflineCountryHarness.make(in: directory, offering: [])
            let stored = await harness.countries.storedByteCount()
            #expect(stored == 0)
        }
    }

    @Test("a file counted twice is one file")
    func sameFileTwice() async throws {
        try await OfflineCountryFixture.withDirectory { directory in
            let file = directory.appending(path: "one.pmtiles")
            try basemap.write(to: file)
            let stored = await OfflineCountryStore.byteCount(ofFilesAt: [file, file])
            #expect(stored == Int64(basemap.count))
        }
    }

    /// A folder that cannot be searched: the file in it is there, and
    /// nothing can be learned about it. That is not a file of no size.
    @Test("a file whose size cannot be read makes the amount unknown, not smaller")
    func unreadableSize() async throws {
        try await OfflineCountryFixture.withDirectory { directory in
            let locked = directory.appending(path: "locked", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true)
            let hidden = locked.appending(path: "hidden.pmtiles")
            try basemap.write(to: hidden)
            let readable = directory.appending(path: "readable.pmtiles")
            try extras.write(to: readable)

            try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked.path)
            defer {
                try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path)
            }
            let stored = await OfflineCountryStore.byteCount(ofFilesAt: [readable, hidden])
            #expect(stored == nil)
        }
    }
}
