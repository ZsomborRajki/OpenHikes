//
//  OfflineCountriesStoredBytesTests.swift
//  OpenHikesTests
//
//  What the downloaded countries take on the disk, which Settings adds into
//  what the app is said to keep. The index says what each file should be and
//  keeps an area whose file has gone or was cut short, so that it can be
//  repaired; added up, it counts archives that are not on the device. What
//  is shown is measured, again whenever the files change, and only while
//  nothing newer is owed (#1717).
//

import Foundation
@testable import OpenHikes
import SwiftUI
import Synchronization
import Testing
import UIKit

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
        writing files: [OfflineCountryManifest.Role: Data],
        measuresFiles: (@Sendable ([URL]) async -> Int64?)? = nil
    ) async throws -> OfflineCountryHarness {
        let store = OfflineCountryStore(directory: directory)
        try store.prepare()
        let country = OfflineCountryFixture.country(bytes: basemap, extras: extras)
        for file in country.files {
            try files[file.role]?.write(to: store.fileURL(for: file))
        }
        try store.write(installed: [OfflineCountryStore.Record(country: country, installedAt: .now)])
        return await OfflineCountryHarness.make(in: directory, offering: [country], measuresFiles: measuresFiles)
    }

    private func host(_ view: some View) throws -> UIWindow {
        let scene = try #require(
            UIApplication.shared.connectedScenes.lazy.compactMap { $0 as? UIWindowScene }.first,
            "app-hosted tests run inside the app, which has a scene"
        )
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        window.rootViewController = UIHostingController(rootView: view)
        window.isHidden = false
        window.layoutIfNeeded()
        return window
    }

    private func close(_ window: UIWindow) {
        window.isHidden = true
        window.rootViewController = nil
    }

    /// Applies whatever the last change invalidated, now rather than later.
    private func render(_ window: UIWindow) {
        window.rootViewController?.view.setNeedsLayout()
        window.layoutIfNeeded()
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

    /// The issue's case: Settings is open and has measured an area whose
    /// basemap has gone, and the repair lands with the index's total as it
    /// was, since the index counted the basemap all along. The screen is
    /// hosted as both Settings screens measure, and nothing opens it again or
    /// asks it to measure: the amount it shows has to move by itself.
    @Test("a screen left open shows a repair that leaves the index's total as it was")
    func repairUnderAnOpenScreen() async throws {
        try await OfflineCountryFixture.withDirectory { directory in
            let harness = try await launch(in: directory, writing: [.extras: extras])
            let countries = harness.countries
            let screen = ShownAmounts()
            let window = try host(MeasuringScreen(countries: countries, shown: screen))
            defer { close(window) }
            await settleDelegateHop(until: "the open screen shows the area without its basemap") {
                render(window)
                return screen.amounts.last == Int64(extras.count)
            }
            let indexed = countries.installedByteCount

            countries.repair("SI")
            try harness.downloader.land(.basemap, as: basemap)
            await settleDelegateHop(until: "the open screen shows the basemap back") {
                render(window)
                return screen.amounts.last == Int64(basemap.count + extras.count)
            }
            #expect(countries.installedByteCount == indexed, "the index's total is as it was")
        }
    }

    /// A measurement begun before the repair landed, and finished after the
    /// one made since: it found the area without its basemap, and shown, it
    /// would put that back over the whole figure.
    @Test("a measurement the files changed under is never shown")
    func measurementOvertaken() async throws {
        try await OfflineCountryFixture.withDirectory { directory in
            let late = LateMeasurement()
            let harness = try await launch(in: directory, writing: [.extras: extras]) { urls in
                await late.measure(urls)
            }
            let countries = harness.countries
            let first = Task {
                var figures: [Int64?] = []
                await countries.measureStoredBytes { figures.append($0) }
                return figures
            }
            await settleDelegateHop(until: "the first measurement is held") { late.isHolding }

            countries.repair("SI")
            try harness.downloader.land(.basemap, as: basemap)
            await settleDelegateHop(until: "the basemap is back") { !countries.needsRepair("SI") }
            var shown: Int64?
            await countries.measureStoredBytes { shown = $0 }
            #expect(shown == Int64(basemap.count + extras.count))

            late.release()
            #expect(await first.value.isEmpty, "the area as it was before the repair is not shown")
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

/// A screen that shows what the areas take, measuring them as Settings'
/// *Offline Maps* row and the storage page do.
private struct MeasuringScreen: View {
    let countries: OfflineCountries
    let shown: ShownAmounts

    var body: some View {
        Text(verbatim: "Offline Maps")
            .measuringOfflineCountries(countries) { shown.amounts.append($0) }
    }
}

/// Every amount a ``MeasuringScreen`` was handed, in order.
private final class ShownAmounts {
    var amounts: [Int64?] = []
}

/// Measures as the store does, and holds the first measurement's answer back
/// until ``release()``: a read that finishes late. Every later one answers at
/// once.
nonisolated private final class LateMeasurement: Sendable {
    private struct State {
        var isArmed = true
        var waiting: CheckedContinuation<Void, Never>?
    }

    private let state = Mutex(State())

    /// Whether the first measurement has measured and is waiting.
    var isHolding: Bool { state.withLock { $0.waiting != nil } }

    func measure(_ urls: [URL]) async -> Int64? {
        let bytes = await OfflineCountryStore.byteCount(ofFilesAt: urls)
        await withCheckedContinuation { waiting in
            let isHeld = state.withLock { state in
                guard state.isArmed else { return false }
                state.isArmed = false
                state.waiting = waiting
                return true
            }
            if !isHeld { waiting.resume() }
        }
        return bytes
    }

    func release() {
        let waiting = state.withLock { state in
            defer { state.waiting = nil }
            return state.waiting
        }
        waiting?.resume()
    }
}
