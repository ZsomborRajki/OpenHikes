//
//  OfflineCountriesSystemCancelTests.swift
//  OpenHikesTests
//
//  A transfer the system cancels: for the app closed by hand in the app
//  switcher, for background updates turned off, or for want of resources. Its
//  area says that it failed and carries on from where it stopped, also where
//  the session says so before the launch has made the area's row. One the
//  hiker cancelled leaves nothing.
//

import Foundation
@testable import OpenHikes
import Testing

@MainActor
@Suite("Offline countries: a transfer the system cancels")
struct OfflineCountriesSystemCancelTests {
    private let basemap = OfflineCountryFixture.archive(
        [VectorTileAddress(z: 0, x: 0, y: 0): Data("world".utf8)],
        maximumZoom: 0
    )
    private let extras = Data("extras".utf8)
    private let partial = Data("partial".utf8)

    private var slovenia: OfflineCountryManifest.Country {
        OfflineCountryFixture.country(bytes: basemap, extras: extras)
    }

    private func key(
        _ role: OfflineCountryManifest.Role,
        of country: OfflineCountryManifest.Country
    ) -> OfflineCountryDownloadKey {
        OfflineCountryDownloadKey(country: country.id, build: country.build, role: role)
    }

    /// The error a cancelled task ends with, as the session words it: with the
    /// system's `reason`, or without one where the app cancelled it.
    private func cancellation(reason: Int?, resumeData: Data? = nil) -> NSError {
        var info: [String: Any] = [:]
        info[NSURLErrorBackgroundTaskCancelledReasonKey] = reason
        info[NSURLSessionDownloadTaskResumeData] = resumeData
        return NSError(domain: NSURLErrorDomain, code: NSURLErrorCancelled, userInfo: info)
    }

    private func pendingStore(
        _ countries: [OfflineCountryManifest.Country],
        in directory: URL
    ) throws -> OfflineCountryStore {
        let store = OfflineCountryStore(directory: directory)
        try store.prepare()
        try store.write(pending: countries.map { country in
            OfflineCountryStore.Pending(country: country, roles: country.files.map(\.role))
        })
        return store
    }

    private func model(
        over store: OfflineCountryStore,
        offering offered: [OfflineCountryManifest.Country],
        downloader: StubCountryDownloader,
        checksFile: @escaping @Sendable (OfflineCountryManifest.File, URL) async -> Bool = { _, _ in true }
    ) -> OfflineCountries {
        OfflineCountries(
            store: store,
            server: StubCountryServer(OfflineCountryFixture.manifest(offered)),
            downloader: downloader,
            archives: OfflineCountryArchives(),
            freeSpace: { 1 << 40 },
            checksFile: checksFile
        )
    }

    @Test(
        "the row says that it failed, keeps what landed, and Try Again carries on from where the file stopped",
        arguments: [
            NSURLErrorCancelledReasonUserForceQuitApplication,
            NSURLErrorCancelledReasonBackgroundUpdatesDisabled,
            NSURLErrorCancelledReasonInsufficientSystemResources,
        ]
    )
    func cancelledUnderARow(reason: Int) async throws {
        try await OfflineCountryFixture.withDirectory { directory in
            let harness = await OfflineCountryHarness.make(in: directory, offering: [slovenia])
            harness.countries.download(slovenia)
            try harness.downloader.land(.extras, as: extras)
            harness.downloader.progress(.basemap, 40)
            let request = try #require(harness.downloader.requests.first { $0.key.role == .basemap })
            let pending = harness.store.pending()

            harness.downloader.onEvent?(.stopped(
                request.transfer,
                by: cancellation(reason: reason, resumeData: partial)
            ))

            #expect(harness.countries.downloads["SI"]?.phase == .failed(.connection))
            #expect(harness.countries.downloads["SI"]?.writtenBytes == 40 + Int64(extras.count))
            #expect(slovenia.files.filter(harness.store.isStaged).map(\.role) == [.extras])
            #expect(harness.store.pending() == pending)

            await harness.countries.retry("SI")
            #expect(harness.downloader.requests.map(\.key.role) == [.basemap, .extras, .basemap])
            #expect(harness.downloader.requests.last?.resumeData == partial)
        }
    }

    /// The session promises no reason, and the app's own cancel of a task this
    /// launch started never reaches the model.
    @Test("a cancel with no reason, of a task this launch started and did not cancel, fails the row too")
    func cancelledWithoutAReason() async throws {
        try await OfflineCountryFixture.withDirectory { directory in
            let harness = await OfflineCountryHarness.make(in: directory, offering: [slovenia])
            harness.countries.download(slovenia)
            let request = try #require(harness.downloader.requests.first { $0.key.role == .basemap })

            harness.downloader.onEvent?(.stopped(
                request.transfer,
                by: cancellation(reason: nil, resumeData: partial)
            ))

            #expect(harness.countries.downloads["SI"]?.phase == .failed(.connection))
            await harness.countries.retry("SI")
            #expect(harness.downloader.requests.last?.resumeData == partial)
        }
    }

    /// A launch can hear the end of a task the hiker had cancelled in the one
    /// before it, after asking for the same area again.
    @Test("the hiker's own cancel, heard late, leaves the row as it was")
    func cancelledByTheHiker() async throws {
        try await OfflineCountryFixture.withDirectory { directory in
            let store = try pendingStore([slovenia], in: directory)
            let downloader = StubCountryDownloader()
            downloader.stillRunning = [key(.basemap, of: slovenia): 40, key(.extras, of: slovenia): 1]
            let countries = model(over: store, offering: [], downloader: downloader)
            await countries.start()

            downloader.onEvent?(.stopped(
                OfflineCountryTransfer(key: key(.basemap, of: slovenia), task: 77),
                by: cancellation(reason: nil, resumeData: partial)
            ))

            #expect(countries.downloads["SI"]?.phase == .downloading)
            #expect(countries.downloads["SI"]?.writtenBytes == 41)
        }
    }

    nonisolated enum Moment: CaseIterable {
        /// The session speaks as soon as the model makes it.
        case beforeTheLaunchReads
        case beforeTheSessionLists
    }

    @Test(
        "a transfer that ended while the app was away is carried on from where it stopped",
        arguments: Moment.allCases
    )
    func heardBeforeTheRow(_ moment: Moment) async throws {
        try await OfflineCountryFixture.withDirectory { directory in
            let store = try pendingStore([slovenia], in: directory)
            let landed = try #require(slovenia.files.first { $0.role == .extras })
            try extras.write(to: store.stagedURL(for: landed))
            let downloader = StubCountryDownloader()
            downloader.listingGate.close()
            let countries = model(over: store, offering: [slovenia], downloader: downloader)
            let stop = OfflineCountryDownloadEvent.stopped(
                OfflineCountryTransfer(key: key(.basemap, of: slovenia), task: 77),
                by: cancellation(reason: NSURLErrorCancelledReasonUserForceQuitApplication, resumeData: partial)
            )

            if moment == .beforeTheLaunchReads { downloader.onEvent?(stop) }
            let launch = Task { await countries.start() }
            await settleDelegateHop(until: "the launch waits on the session's tasks") {
                downloader.listingGate.isHolding
            }
            if moment == .beforeTheSessionLists { downloader.onEvent?(stop) }
            downloader.listingGate.open()
            await launch.value

            #expect(countries.downloads["SI"]?.phase == .failed(.connection))
            #expect(downloader.requests.isEmpty, "nothing comes again unasked")
            #expect(store.isStaged(landed))
            await countries.retry("SI")
            #expect(downloader.requests.map(\.key.role) == [.basemap])
            #expect(downloader.requests.last?.resumeData == partial)
        }
    }

    /// Checking an area's files takes seconds, and the next area's row waits
    /// for it with what the session listed before.
    @Test("a transfer that ends while the launch checks the area before it is not taken for running")
    func endsWhileAnotherAreaIsChecked() async throws {
        let austria = OfflineCountryFixture.northernCountry(bytes: basemap)
        try await OfflineCountryFixture.withDirectory { directory in
            let store = try pendingStore([austria, slovenia], in: directory)
            try basemap.write(to: store.stagedURL(for: try #require(austria.files.first)))
            let downloader = StubCountryDownloader()
            downloader.stillRunning = [key(.basemap, of: slovenia): 40, key(.extras, of: slovenia): 1]
            let gate = TestGate()
            let countries = model(over: store, offering: [], downloader: downloader) { _, _ in
                await gate.wait()
                return true
            }
            let launch = Task { await countries.start() }
            await settleDelegateHop(until: "the first area is being checked") { gate.isHolding }

            downloader.onEvent?(.stopped(
                OfflineCountryTransfer(key: key(.basemap, of: slovenia), task: 77),
                by: NSError(domain: NSURLErrorDomain, code: NSURLErrorNetworkConnectionLost)
            ))
            gate.open()
            await launch.value

            #expect(countries.isInstalled("AT"))
            #expect(countries.downloads["SI"]?.phase == .failed(.connection))
            #expect(countries.downloads["SI"]?.progress(of: .extras).isInFlight == true, "its other file still comes")
        }
    }

    @Test("an area cancelled before the launch reaches it keeps nothing of a transfer that had stopped")
    func cancelledBeforeTheRow() async throws {
        try await OfflineCountryFixture.withDirectory { directory in
            let store = try pendingStore([slovenia], in: directory)
            let downloader = StubCountryDownloader()
            downloader.listingGate.close()
            let countries = model(over: store, offering: [slovenia], downloader: downloader)
            let launch = Task { await countries.start() }
            await settleDelegateHop(until: "the launch waits on the session's tasks") {
                downloader.listingGate.isHolding
            }
            downloader.onEvent?(.stopped(
                OfflineCountryTransfer(key: key(.basemap, of: slovenia), task: 77),
                by: cancellation(reason: NSURLErrorCancelledReasonUserForceQuitApplication, resumeData: partial)
            ))
            #expect(countries.cancel("SI"))
            downloader.listingGate.open()
            await launch.value
            #expect(countries.downloads.isEmpty)
            #expect(store.pending().isEmpty)

            countries.download(slovenia)
            #expect(downloader.requests.map(\.resumeData) == [nil, nil])
        }
    }
}
