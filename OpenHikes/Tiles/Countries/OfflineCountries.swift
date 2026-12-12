//
//  OfflineCountries.swift
//  OpenHikes
//
//  The areas a hiker can download for the OpenHikes map, and the ones they
//  have (#1482): what *Offline Maps* lists, what the hike screen's *Offline*
//  button offers, and what fills ``OfflineCountryArchives`` for the tile cache
//  to draw from. An area is a country, or a state or province of one of the
//  few too big for one download.
//
//  One owner, on the main actor. The list comes from the tile server's
//  manifest, kept on the device so it is there with no signal. A download is
//  an area's files in the background session (``OfflineCountryDownloading``),
//  each checked against the manifest's SHA-256 before it is moved into place
//  (``OfflineCountryStore``); an update downloads the new build beside the old
//  one and deletes the old one only once the new one is in. Each download in
//  progress is an object of its own, so a progress tick re-runs its row and
//  nothing above it. What the screens read is `OfflineCountries+Listing.swift`.
//
//  *Extra Detail* and *Elevation Data* say what the hiker means to keep:
//  zoom 15, with its buildings and most of its points, and the heights'
//  squares. A download reads them as it starts. Neither changes an area
//  already down, by the owner's decision: a switch that brought its files to
//  every area as it was turned on started gigabytes nobody had asked for,
//  and one that deleted them as it was turned off took them from areas the
//  hiker meant to keep whole. An area's row offers what the switches ask for
//  that it lacks, with what that costs, and what it holds that they no
//  longer ask for, and only a tap on either brings or deletes anything
//  (`OfflineCountries+Extras.swift`). Each area's record says which of the
//  two it has.
//
//  One kind of file still comes unasked: what every download takes, where a
//  build already listed gained it after an area was down, as the day hikes'
//  squares, the trail graph's regions and the places' squares were
//  (``bringGainedFiles()``). It is no switch's: megabytes for the day hikes
//  and the places, and for the trail graph up to a quarter of the map in a
//  dense country, which the owner chose to bring all the same.
//
//  A download is `.speculative`, as a bulk tile download is: it waits for
//  Wi-Fi, and it is refused outright in Low Power Mode or while the device is
//  hot (``TileNetworkPolicy``).
//
//  What the index names is the area's whether or not the map can open it
//  (#1534). A file that will not open, cut short or gone or refused by the
//  device for now, is offered again on its own (``unopenable``), and opened
//  again each time the app comes to the front, so a failure that passes
//  deletes nothing that was checked. Only an area whose basemap opened is
//  drawn, and only that counts as saved.
//

import CoreLocation
import Foundation
import Observation
import os

@MainActor
@Observable
final class OfflineCountries {
    enum Failure: Equatable, Sendable {
        /// The connection failed or the server did.
        case connection
        /// The device has no room for it.
        case space
        /// It came down, and is not the file the manifest describes.
        case damaged
        /// Low Power Mode is on, or the device is hot.
        case conserving
    }

    enum ListPhase: Equatable {
        case idle
        case loading
        case loaded
        case failed
    }

    /// What this launch has read of the device's own two lists, the index
    /// and the downloads under way.
    enum Holdings: Equatable {
        /// Not yet, or not at all on a launch that keeps no archives.
        case unread
        case read
        /// One is kept and cannot be read, so nothing downloads until
        /// ``start()`` reads both: a download writes both, and written over
        /// one this launch cannot read, it would leave what that one names
        /// to the next sweep.
        case unreadable
    }

    typealias Country = OfflineCountryManifest.Country
    typealias Record = OfflineCountryStore.Record

    private(set) var listPhase = ListPhase.idle
    /// What the server offers that this app can draw.
    private(set) var offered: [Country] = [] {
        // Every read of the list writes it, mostly with what it held.
        didSet { if offered != oldValue { catalogRevision &+= 1 } }
    }
    /// What is downloaded, by area code.
    private(set) var installed: [String: Record] = [:] {
        didSet {
            catalogRevision &+= 1
            storedRevision &+= 1
        }
    }
    /// Counts the changes to what ``listed`` is read from. A screen that
    /// keeps something worked out from the list keys it to this rather than
    /// to the areas' codes: a new build of an area keeps its code and
    /// changes its files, its size and maybe its outline.
    private(set) var catalogRevision = 0
    /// Counts the changes to what ``storedByteCount()`` measures: which
    /// files the index names, and those files on the disk, each moved into
    /// place, back to staging or deleted (``changingFiles(_:)``). Settings
    /// measures again whenever it moves, rather than when the index's total
    /// does: a repair puts back a file the index counted all along, and
    /// leaves that total as it was (#1717).
    private(set) var storedRevision = 0
    /// What is coming down, by area code.
    private(set) var downloads: [String: OfflineCountryDownload] = [:]
    /// Whether an area brings its zoom 15 too: *Extra Detail*.
    private(set) var includesDetail: Bool
    /// Whether an area brings its heights too: *Elevation Data*.
    private(set) var includesElevation: Bool
    private(set) var holdings = Holdings.unread
    /// The areas the launch may yet pick a download up for: those the list
    /// of downloads under way named as it began, until
    /// ``resumePending(_:)`` has reached each, or the hiker has cancelled
    /// it. Such an area has no row in ``downloads``, though the session may
    /// be bringing its files. So nothing is started for it, and its row
    /// offers nothing: a second transfer of a file would write over the
    /// first's, and what a tap deleted, the download picked up a moment
    /// later would put back. Observed, so a row offers again once the
    /// launch has passed its area.
    private(set) var recovering: Set<String> = []
    /// The files of each downloaded area that the archives' last opening
    /// could not open, by area code: still the index's, and on no map.
    private(set) var unopenable: [String: Set<OfflineCountryManifest.Role>] = [:]
    /// The outlines *Offline Maps* draws on the map behind it.
    @ObservationIgnored let outlines = OfflineCountryOutlines()

    @ObservationIgnored private let store: OfflineCountryStore
    @ObservationIgnored private let server: (any OfflineCountryServing)?
    @ObservationIgnored private let downloader: (any OfflineCountryDownloading)?
    @ObservationIgnored private let archives: OfflineCountryArchives?
    @ObservationIgnored private let defaults: UserDefaults?
    @ObservationIgnored private let networkDecision: () -> TileNetworkDecision
    @ObservationIgnored private let archivesDidChange: () -> Void
    /// Told after the map whenever the archives are opened anew, for what
    /// reads the downloads other than the map: a walk's junction warnings,
    /// which read the trail graph again where they could not
    /// (`JunctionGuide.downloadsDidChange()`). Set by the composition root,
    /// which builds the guide after this.
    @ObservationIgnored var downloadsDidOpen: () -> Void = { /* nothing else reads them */ }
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let freeSpace: () -> Int64?
    /// Whether a staged file is the file the manifest names, to the byte —
    /// ``OfflineCountryStore/isWhole(_:at:)``, unless a suite holds the
    /// answer back.
    @ObservationIgnored private let checksFile: @Sendable (OfflineCountryManifest.File, URL) async -> Bool
    /// What ``storedByteCount()`` measures the areas' files with —
    /// ``OfflineCountryStore/byteCount(ofFilesAt:)``, unless a suite holds
    /// the answer back.
    @ObservationIgnored let measuresFiles: @Sendable ([URL]) async -> Int64?
    /// The read of the server's list under way, which a second caller waits
    /// for rather than going by the list before it.
    @ObservationIgnored private var listRead: Task<Void, Never>?
    /// Counts the openings of the archives, so an opening that finishes after
    /// a later one is dropped rather than put back over it.
    @ObservationIgnored private var archiveGeneration = 0
    /// Whether the launch is still picking up what was coming down. Until it
    /// has, an area it is bringing has no row in ``downloads``, and bringing
    /// the areas to the list would ask for that file a second time, to the
    /// same staging path, so ``bringGainedFiles()`` waits for the launch's
    /// own.
    @ObservationIgnored private var isRecovering = false
    /// The launch's opening of the archives, which a launch with none has
    /// nothing to wait for: see ``launchOpening(within:)``.
    @ObservationIgnored private(set) lazy var launchOpened = LaunchOpening(isOpen: archives == nil)

    nonisolated static let logger = Logger(subsystem: "OpenHikes", category: "OfflineCountries")
    /// Room left over on the volume after a download, so an area never takes
    /// the last of the hiker's storage.
    static let spareBytes: Int64 = 500 * 1024 * 1024

    init(
        store: OfflineCountryStore,
        server: (any OfflineCountryServing)?,
        downloader: (any OfflineCountryDownloading)?,
        archives: OfflineCountryArchives?,
        defaults: UserDefaults? = nil,
        networkDecision: @escaping () -> TileNetworkDecision = { .allowed },
        archivesDidChange: @escaping () -> Void = { /* nothing draws from them */ },
        now: @escaping () -> Date = Date.init,
        freeSpace: (() -> Int64?)? = nil,
        checksFile: @escaping @Sendable (OfflineCountryManifest.File, URL) async -> Bool = { file, url in
            await OfflineCountryStore.isWhole(file, at: url)
        },
        measuresFiles: @escaping @Sendable ([URL]) async -> Int64? = { urls in
            await OfflineCountryStore.byteCount(ofFilesAt: urls)
        }
    ) {
        self.store = store
        self.server = server
        self.downloader = downloader
        self.archives = archives
        self.defaults = defaults
        self.networkDecision = networkDecision
        self.archivesDidChange = archivesDidChange
        self.now = now
        // The volume the store is on, unless a suite says how full it is.
        self.freeSpace = freeSpace ?? { store.availableBytes() }
        self.checksFile = checksFile
        self.measuresFiles = measuresFiles
        includesDetail = defaults?.object(forKey: SettingsKey.offlineCountriesDetail) as? Bool
            ?? SettingsDefault.offlineCountriesDetail
        includesElevation = defaults?.object(forKey: SettingsKey.offlineCountriesElevation) as? Bool
            ?? SettingsDefault.offlineCountriesElevation
        downloader?.onEvent = { [weak self] event in self?.handle(event) }
    }

    nonisolated deinit { /* intentionally empty */ }

    /// Whether this launch can list and download areas at all: it has a
    /// server, and the device's own lists are not ones it cannot read.
    var isAvailable: Bool { server != nil && holdings != .unreadable }

    /// Brings to every area down, and not coming down, the files its build
    /// has gained on the list that every download takes: its day hikes, its
    /// trail graph and its places, where it came down before its build
    /// listed them.
    /// Never what a switch decides, which only the hiker's tap brings
    /// (``extend(_:)``). An area
    /// the server has a newer build of is left for its update: the server
    /// deletes a build it has moved past, and asking for that build's files
    /// failed at every launch. So is one with a file that would not open,
    /// for the hiker's *Try Again*, which brings these with it: here it
    /// would come down again unasked at every launch, even where the device
    /// only refused a read for the moment. Nothing is brought while the
    /// launch picks up what was coming down (``isRecovering``); the launch
    /// brings them once it has.
    private func bringGainedFiles() {
        guard !isRecovering else { return }
        for record in installed.values where downloads[record.country.id] == nil {
            guard !needsRepair(record.country.id), let listed = offeredBuild(of: record) else { continue }
            let gained = Self.gained(by: listed, since: record)
            if !gained.isEmpty { begin(listed, bringing: gained) }
        }
    }

    /// Whether the switches ask for a file of `role`, as one every download
    /// takes always is.
    func wants(_ role: OfflineCountryManifest.Role) -> Bool {
        (includesDetail || !role.isDetail) && (includesElevation || !role.isElevation)
    }

    /// The area `record` is of, as the list offers it now, where the list
    /// offers the same build: what it names may have grown since the area
    /// came down. `nil` where the list offers another build, or none.
    func offeredBuild(of record: Record) -> Country? {
        offered.first { $0.id == record.country.id && $0.build == record.country.build }
    }

    /// The files `listed` names that every download takes and `record`, an
    /// area down as the same build, does not hold: what the build gained on
    /// the list since the area came down.
    nonisolated static func gained(by listed: Country, since record: Record) -> [OfflineCountryManifest.File] {
        let held = Set(record.files.map(\.fileName))
        return listed.files.filter { !$0.role.isOptional && !held.contains($0.fileName) }
    }

    /// Where the file of every downloaded area is kept, whether or not it is
    /// there: what ``storedByteCount()`` measures.
    var installedFileURLs: [URL] {
        installed.values.flatMap(\.files).map { store.fileURL(for: $0) }
    }

    // MARK: - The list

    /// Reads the server's list. A caller that asks while a read is out waits
    /// for that one, so what it does next goes by the list as it is now.
    func refreshList() async {
        if let listRead {
            await listRead.value
            return
        }
        let read = Task { await readList() }
        listRead = read
        await read.value
        listRead = nil
    }

    private func readList() async {
        guard let server else { return }
        listPhase = .loading
        do {
            let manifest = try await server.manifest()
            offered = manifest.readableCountries
            listPhase = .loaded
            // A build already down may name a file it did not.
            bringGainedFiles()
            await Self.cache(manifest, in: store)
        } catch {
            Self.logger.error("Country list: \(String(describing: error), privacy: .public)")
            listPhase = .failed
        }
    }

    // MARK: - Downloads

    /// Starts `country`, or its update, taking what *Extra Detail* and
    /// *Elevation Data* say as it starts; of an area on the device as that
    /// build, only what would not open (``filesToFetch(for:)``).
    func download(_ country: Country) {
        begin(country, bringing: filesToFetch(for: country))
    }

    /// Starts a download of `files`, some or all of `country`'s. A refusal
    /// is shown on its row. Nothing starts before the device's own lists are
    /// read (``Holdings``), and no transfer before the list of downloads
    /// under way names it: a relaunch picks up only what that list names,
    /// and sweeps the staged files of the rest.
    ///
    /// Of an area already down as that build, `files` holds every file the
    /// entry names that every download takes and the area lacks
    /// (``gained(by:since:)``), whatever else it holds: the area's record
    /// takes the entry once they land, and would name a file never brought.
    ///
    /// Nothing starts for an area the launch may yet pick a download up for
    /// (``recovering``).
    func begin(_ country: Country, bringing files: [OfflineCountryManifest.File]) {
        guard let server, let downloader, holdings == .read, !recovering.contains(country.id),
              downloads[country.id].map(\.hasFailed) ?? true, !files.isEmpty
        else { return }
        let decision = networkDecision()
        let download = OfflineCountryDownload(
            country: country,
            files: files,
            phase: decision.isAllowed ? .downloading : .waitingForWiFi
        )
        // Before any refusal, so that one keeps what an earlier try got down
        // and the next try asks only for the rest.
        let previous = downloads[country.id]
        if let previous { download.resume(from: previous) }
        downloads[country.id] = download
        if decision.reason == "low-power-mode" || decision.reason == "thermal" {
            download.set(.failed(.conserving))
            return
        }
        // Room for what has not come down, of this area and of the others
        // coming down beside it: what has is on the volume already.
        let needed = download.remainingBytes + bytesOwed(besides: country.id) + Self.spareBytes
        if let free = freeSpace(), free < needed {
            download.set(.failed(.space))
            return
        }
        // A failed write leaves the list as it was, still naming whatever an
        // earlier try has out, and Try Again writes it once there is room.
        let isListed = writePending { pending in
            pending.removeAll { $0.country.id == country.id }
            pending.append(OfflineCountryStore.Pending(country: country, roles: files.map(\.role)))
        }
        guard isListed else {
            download.set(.failed(.space))
            return
        }
        if let previous { abandon(previous, besides: download) }
        // A file a transfer is still out for is left to it: a sibling's
        // failure is what this retries.
        for file in files where download.staged[file.role] == nil && !download.inFlight.contains(file.role) {
            let task = downloader.start(
                Self.key(country, file),
                from: server.url(of: file),
                stagingAt: store.stagedURL(for: file),
                resumeData: download.resumeData[file.role]
            )
            download.began(file.role, transfer: task)
        }
        if download.isStaged {
            Task { await finish(download) }
        }
    }

    /// What downloading `country` asks for. Of an area not on the device, or
    /// on it as another build, every file *Extra Detail* and *Elevation
    /// Data* say. Of one on it as that build, the files it holds that the
    /// map could not open, and with them what its build has gained that
    /// every download takes: what a switch decides comes to an area already
    /// down by ``extend(_:)`` alone.
    func filesToFetch(for country: Country) -> [OfflineCountryManifest.File] {
        guard let record = installed[country.id], record.country.build == country.build else {
            return country.files(withDetail: includesDetail, withElevation: includesElevation)
        }
        let failed = unopenable[country.id] ?? []
        return record.files.filter { failed.contains($0.role) } + Self.gained(by: country, since: record)
    }

    /// Stops `id`'s download and keeps nothing it brought. A launch that has
    /// yet to pick up what was coming down holds no row for it, so the list
    /// of downloads under way says whether there is one: taken off that
    /// list, it is left alone by the launch (``resumePending(_:)``) rather
    /// than installed after the hiker ended it.
    ///
    /// **Taken off that list first, or not stopped at all.** A list that
    /// cannot be written, or read, still names the download, and the next
    /// launch would bring back as failed a row whose staged files this had
    /// deleted. So a refusal stops nothing and deletes nothing: the row
    /// stays, its transfers run on, the list and the staged files still
    /// agree, and Cancel can be tried again. Answers whether the download is
    /// stopped, as one never started always is.
    @discardableResult func cancel(_ id: String) -> Bool {
        // A list that cannot be read may name it, so it is written as one
        // that does: refused, as ``writePending(_:)`` refuses such a list.
        let (waiting, mayBeListed) = switch store.downloadsUnderWay() {
        case .holding(let pending): (pending.filter { $0.country.id == id }, pending.contains { $0.country.id == id })
        case .unreadable: ([OfflineCountryStore.Pending](), true)
        }
        guard downloads[id] != nil || !waiting.isEmpty else { return true }
        if mayBeListed, !writePending({ $0.removeAll { $0.country.id == id } }) { return false }
        // Off the list, so the launch picks nothing up for it any more.
        recovering.remove(id)
        let download = downloads.removeValue(forKey: id)
        downloader?.cancel(country: id)
        let files = (download?.files ?? []) + waiting.flatMap(\.files)
        for staged in Set(files.map(store.stagedURL(for:))) {
            try? FileManager.default.removeItem(at: staged)
        }
        return true
    }

    /// Deletes a downloaded area, and the tiles drawn from it go with the
    /// cache as any tile does. A download still under way for it, of its
    /// zoom 15 or of an update, goes too, and first: landing later, it would
    /// put back an area with none of its other files left, so an area whose
    /// download cannot be stopped stays until it can.
    func delete(_ id: String) {
        guard installed[id] != nil, cancel(id) else { return }
        let before = installed
        guard let record = installed.removeValue(forKey: id), commitIndex(restoring: before) else { return }
        forgetUnopenable(record.files.map(\.role), of: id)
        reopenArchives()
        changingFiles { store.remove(record.files, keeping: Array(installed.values)) }
    }

    private func handle(_ event: OfflineCountryDownloadEvent) {
        switch event {
        case let .wrote(transfer, bytes):
            download(for: transfer)?.wrote(bytes, of: transfer.key.role)
        case let .finished(transfer, staged):
            guard let download = download(for: transfer),
                  let file = download.files.first(where: { $0.role == transfer.key.role })
            else { return }
            download.landed(file, at: staged)
            if download.isStaged {
                Task { await finish(download) }
            }
        case let .failed(transfer, resumeData, cancelled):
            guard !cancelled else { return }
            download(for: transfer)?.stopped(transfer.key.role, resumeData: resumeData)
        }
    }

    /// The download a transfer is for: of its area and build, asking for its
    /// file, and by that transfer. A try that replaced a failed one with
    /// fewer files, once *Extra Detail* was turned off, stops the earlier
    /// try's other transfers (``abandon(_:besides:)``), whose last events
    /// can still arrive, and they are no part of it; nor is a transfer a
    /// cancel ended, whose events can still arrive after the same file was
    /// asked for again under the same key.
    private func download(for transfer: OfflineCountryTransfer) -> OfflineCountryDownload? {
        let key = transfer.key
        guard let download = downloads[key.country], download.country.build == key.build,
              download.files.contains(where: { $0.role == key.role }),
              download.isCurrent(transfer.task, for: key.role)
        else { return nil }
        return download
    }

    /// Checks every staged file, then moves them into place.
    ///
    /// **Only while it is still the area's download.** Each check is a wait
    /// of seconds, over which the hiker can cancel this try and start another
    /// of the same build, which stages its files at the same paths. A check
    /// that resumes for a try no longer current touches nothing: deleting a
    /// file it found broken would delete the new try's, and installing would
    /// install it.
    private func finish(_ download: OfflineCountryDownload) async {
        guard download.phase != .checking else { return }
        download.set(.checking)
        let country = download.country
        for file in download.files {
            let staged = store.stagedURL(for: file)
            let isWhole = await checksFile(file, staged)
            guard downloads[country.id] === download else { return }
            guard isWhole else {
                try? FileManager.default.removeItem(at: staged)
                download.discard(file.role)
                return
            }
        }
        do {
            try changingFiles { try store.install(download.files) }
        } catch {
            let reason = String(describing: error)
            Self.logger.error("Installing \(country.id, privacy: .public): \(reason, privacy: .public)")
            stopInstalling(download)
            return
        }
        let before = installed
        let previous = installed[country.id]
        let sameBuild = previous?.country.build == country.build
        installed[country.id] = Record(
            country: country,
            installedAt: now(),
            hasDetail: download.hasDetail || (sameBuild && previous?.hasDetail == true),
            hasElevation: download.hasElevation || (sameBuild && previous?.hasElevation == true)
        )
        // The old build goes only once the index on disk names the new one:
        // otherwise a relaunch finds neither, and sweeps the new one.
        guard commitIndex(restoring: before) else {
            changingFiles { store.unstage(download.files, keeping: Array(installed.values)) }
            stopInstalling(download)
            return
        }
        reopenArchives()
        if let previous, !sameBuild {
            changingFiles { store.remove(previous.files, keeping: Array(installed.values)) }
        }
        downloads[country.id] = nil
        // Each was checked whole just now, and the opening under way says
        // whether it opens; another build's are gone.
        forgetUnopenable(sameBuild ? download.files.map(\.role) : OfflineCountryManifest.Role.allCases, of: country.id)
        writePending { $0.removeAll { $0.country.id == country.id } }
        bringGainedFiles()
    }

    /// Fails a download whose files could not be moved into place, or named
    /// by the index once they were. What went back to staging is installed
    /// from there by the next try, here or at the next launch, since the
    /// download is still listed as under way; what did not is asked for
    /// again.
    private func stopInstalling(_ download: OfflineCountryDownload) {
        for file in download.files where !FileManager.default.fileExists(atPath: store.stagedURL(for: file).path) {
            download.forget(file.role)
        }
        download.set(.failed(.space))
    }

    private static func key(_ country: Country, _ file: OfflineCountryManifest.File) -> OfflineCountryDownloadKey {
        OfflineCountryDownloadKey(country: country.id, build: country.build, role: file.role)
    }
}

// MARK: - A try that asks for less

extension OfflineCountries {
    /// Stops what `previous`, the failed try `download` replaces, was
    /// bringing that `download` does not ask for, and deletes what it had
    /// staged of it: the zoom 15 of a try made again with *Extra Detail*
    /// turned off, or the heights with *Elevation Data* off. One file
    /// failing stops none of a download's others, so such a transfer was
    /// still out, and left alone it ran on to the end, gigabytes on no row
    /// and in no count of the room left, staged for the next launch's sweep.
    ///
    /// Called only once the list of downloads under way names `download`
    /// alone, so what it stops is on no list: stopped while a list still
    /// named it, a relaunch would bring it back as a download that failed.
    private func abandon(_ previous: OfflineCountryDownload, besides download: OfflineCountryDownload) {
        let kept = Set(download.files.map(\.fileName))
        for file in previous.files where !kept.contains(file.fileName) {
            downloader?.cancel(Self.key(previous.country, file))
            try? FileManager.default.removeItem(at: store.stagedURL(for: file))
        }
    }
}

// MARK: - The index and the list on disk

extension OfflineCountries {
    /// Makes `change` to the areas' files on the disk, and moves
    /// ``storedRevision`` on after it, whether or not it all went through:
    /// an install that fails has still deleted the file cut short that it
    /// was to replace, and moved what it had put in place back to staging.
    private func changingFiles<Result>(_ change: () throws -> Result) rethrows -> Result {
        defer { storedRevision &+= 1 }
        return try change()
    }

    /// Writes ``installed`` as the index, or puts back `previous` when the
    /// write fails, which a caller then deletes nothing for: a file is never
    /// deleted while the index on disk still names it.
    private func commitIndex(restoring previous: [String: Record]) -> Bool {
        do {
            try store.write(installed: installed.values.sorted { $0.country.id < $1.country.id })
            return true
        } catch {
            Self.logger.error("Countries index: \(String(describing: error), privacy: .public)")
            installed = previous
            return false
        }
    }

    /// Changes the list of downloads under way, and says whether the change
    /// is on disk. It never writes over a list that is kept and cannot be
    /// read, which would leave what that list names to the sweep, and a
    /// write that fails leaves the list as it was, because it is atomic.
    @discardableResult private func writePending(_ change: (inout [OfflineCountryStore.Pending]) -> Void) -> Bool {
        guard case var .holding(pending) = store.downloadsUnderWay() else {
            Self.logger.error("Countries' downloads under way: the list cannot be read")
            return false
        }
        change(&pending)
        do {
            try store.write(pending: pending)
            return true
        } catch {
            Self.logger.error("Countries' downloads under way: \(String(describing: error), privacy: .public)")
            return false
        }
    }
}

// MARK: - Extra Detail and Elevation Data

extension OfflineCountries {
    /// Turns *Extra Detail* on or off, for the downloads started from now
    /// on. Nothing on the device changes, and nothing coming down stops:
    /// each area's row offers the difference (``addition(to:)``,
    /// ``removal(from:)``).
    func setIncludesDetail(_ isOn: Bool) {
        guard isOn != includesDetail else { return }
        includesDetail = isOn
        defaults?.set(isOn, forKey: SettingsKey.offlineCountriesDetail)
    }

    /// Turns *Elevation Data* on or off, on *Extra Detail*'s terms.
    func setIncludesElevation(_ isOn: Bool) {
        guard isOn != includesElevation else { return }
        includesElevation = isOn
        defaults?.set(isOn, forKey: SettingsKey.offlineCountriesElevation)
    }

    /// Deletes `files`, what a switch no longer asks for, from the area
    /// `record` is of, which keeps the rest. Answers whether the index on
    /// disk says so. Only ``trim(_:)`` calls it, for the hiker's tap.
    @discardableResult func strip(_ files: [OfflineCountryManifest.File], from record: Record) -> Bool {
        let before = installed
        var stripped = record
        if files.contains(where: \.role.isDetail) { stripped.hasDetail = false }
        if files.contains(where: \.role.isElevation) { stripped.hasElevation = false }
        installed[record.country.id] = stripped
        guard commitIndex(restoring: before) else { return false }
        forgetUnopenable(files.map(\.role), of: record.country.id)
        reopenArchives()
        changingFiles { store.remove(files, keeping: Array(installed.values)) }
        return true
    }
}

#if DEBUG
extension OfflineCountries {
    /// Stands `records` in for the index, for a UI scenario's launch, which
    /// keeps no archives and reads no index: an area on the device with no
    /// file behind it. See ``SeededOfflineCountryServer``.
    func seed(installed records: [Record]) {
        installed = Dictionary(records.map { ($0.country.id, $0) }, uniquingKeysWith: { first, _ in first })
    }
}
#endif

// MARK: - The archives

extension OfflineCountries {
    /// Opens the archives of what is installed now, off the main actor, and
    /// hands them to the map. Two changes in a row open twice at once, and
    /// only the later opening is handed over, whichever finishes first.
    private func reopenArchives() {
        guard let archives else { return }
        archiveGeneration += 1
        let generation = archiveGeneration
        let records = Array(installed.values)
        Task {
            let opened = await Self.open(records, in: store)
            guard generation == archiveGeneration else { return }
            unopenable = opened.unopenable
            archives.replace(with: opened.countries)
            archivesDidChange()
            downloadsDidOpen()
            launchOpened.open()
        }
    }

    /// Forgets that the files in `roles` of the area `id` would not open:
    /// they are gone, or checked whole since.
    private func forgetUnopenable(_ roles: [OfflineCountryManifest.Role], of id: String) {
        guard let failed = unopenable[id] else { return }
        let left = failed.subtracting(roles)
        unopenable[id] = left.isEmpty ? nil : left
    }
}

// MARK: - Launch

extension OfflineCountries {
    /// Opens what is downloaded, picks up what was coming down, and sweeps
    /// what nothing owns. Once a launch, unless the index or the list of
    /// downloads is there and cannot be read: then nothing is opened,
    /// resumed, swept or downloaded, because what a launch cannot read it
    /// cannot call unowned, and the next call starts again. The model asks
    /// again each time a scene becomes active, by when a device that was
    /// locked since it restarted has been unlocked. Once started, it opens
    /// the archives again where one would not open, since the device may
    /// have refused a read that it allows now.
    func start() async {
        guard let archives else { return }
        // Read and marked before the first suspension, so a second call
        // meanwhile finds them read.
        guard holdings != .read else {
            if !unopenable.isEmpty { reopenArchives() }
            return
        }
        do {
            try store.prepare()
        } catch {
            Self.logger.error("Countries directory: \(String(describing: error), privacy: .public)")
        }
        guard case let .holding(records) = store.index(),
              case let .holding(waiting) = store.downloadsUnderWay()
        else {
            Self.logger.error("The countries' lists cannot be read; leaving the directory as it is")
            holdings = .unreadable
            return
        }
        holdings = .read
        isRecovering = true
        // With the areas, in the one turn: no row is drawn for an area
        // between its being listed and its being held for the launch.
        recovering = Set(waiting.map(\.country.id))
        installed = Dictionary(records.map { ($0.country.id, $0) }, uniquingKeysWith: { first, _ in first })
        // Megabytes of outlines, so read off the main actor; and a list
        // fetched while it was read is newer.
        if let cached = await Self.cachedManifest(in: store), listPhase != .loaded {
            offered = cached.readableCountries
        }
        archiveGeneration += 1
        let generation = archiveGeneration
        let opened = await Self.open(records, in: store)
        if generation == archiveGeneration {
            unopenable = opened.unopenable
            archives.replace(with: opened.countries)
            if !records.isEmpty {
                archivesDidChange()
                downloadsDidOpen()
            }
            launchOpened.open()
        }
        await resumePending(waiting)
        recovering = []
        // After the recovery, which may have installed what landed while the
        // app was away: swept against the records from before it, that would
        // go with everything nothing else owns.
        if case let .holding(stillWaiting) = store.downloadsUnderWay() {
            await Self.sweep(store, keeping: Array(installed.values), pending: stillWaiting)
        }
        isRecovering = false
        bringGainedFiles()
    }

    @concurrent
    private static func sweep(
        _ store: OfflineCountryStore,
        keeping records: [Record],
        pending: [OfflineCountryStore.Pending]
    ) async {
        store.sweep(keeping: records, pending: pending)
    }

    /// The manifest last fetched, which carries every area's outline.
    @concurrent
    private static func cachedManifest(in store: OfflineCountryStore) async -> OfflineCountryManifest? {
        store.cachedManifest()
    }

    @concurrent
    private static func cache(_ manifest: OfflineCountryManifest, in store: OfflineCountryStore) async {
        try? store.cache(manifest)
    }

    /// Whether `entry` is a download the index has already installed: its
    /// build, with every file it asked for, none of them staged, coming down
    /// or refused by this launch's opening.
    ///
    /// The install moves the files into place and writes the index before it
    /// takes the entry off the list, so a launch after an interruption
    /// between the two, or a list that refused that last write, finds both.
    /// Picked up, the entry had nothing staged and nothing running, and came
    /// back as a failed download, with Try Again, of an area already drawn.
    /// One for a newer build, or for a file the index does not hold, is a
    /// download still owed, and one whose file would not open is a repair.
    private func isAlreadyInstalled(
        _ entry: OfflineCountryStore.Pending,
        running: [OfflineCountryDownloadKey: Int64]
    ) -> Bool {
        let country = entry.country
        guard let record = installed[country.id], record.country.build == country.build else { return false }
        let held = Set(record.files.map(\.fileName))
        let failed = unopenable[country.id] ?? []
        return entry.files.allSatisfy { file in
            held.contains(file.fileName) && !failed.contains(file.role)
                && running[Self.key(country, file)] == nil
                && !FileManager.default.fileExists(atPath: store.stagedURL(for: file).path)
        }
    }

    /// Picks up what `pending`, read as the launch began, names. The areas
    /// are listed before the session has said what it still has, so the
    /// hiker can delete one meanwhile, or while an earlier entry is checked;
    /// each entry is read again first, and one no longer on the list is left
    /// alone. So is one the hiker cancelled and asked for again meanwhile,
    /// which the list names anew: that download is this launch's, and only
    /// it knows the tasks it started, which tell its events from the
    /// cancelled ones' (``OfflineCountryDownload/isCurrent(_:for:)``).
    ///
    /// An entry the index has already installed is taken off the list rather
    /// than picked up — see ``isAlreadyInstalled(_:running:)``.
    private func resumePending(_ pending: [OfflineCountryStore.Pending]) async {
        guard !pending.isEmpty else { return }
        let running = await downloader?.running() ?? [:]
        for entry in pending {
            // Reached: from here its area has its row, or is nobody's.
            defer { recovering.remove(entry.country.id) }
            guard store.pending().contains(entry),
                  downloads[entry.country.id]?.hasStartedTransfers != true
            else { continue }
            if isAlreadyInstalled(entry, running: running) {
                // Kept when the list refuses the write: the area is drawn
                // either way, and the next launch asks again.
                writePending { $0.removeAll { $0 == entry } }
                continue
            }
            let country = entry.country
            let download = OfflineCountryDownload(country: country, files: entry.files, phase: .downloading)
            downloads[country.id] = download
            for file in entry.files {
                let staged = store.stagedURL(for: file)
                if FileManager.default.fileExists(atPath: staged.path) {
                    download.landed(file, at: staged)
                } else if let written = running[Self.key(country, file)] {
                    download.began(file.role)
                    download.wrote(written, of: file.role)
                } else {
                    download.set(.failed(.connection))
                }
            }
            if download.isStaged { await finish(download) }
        }
    }
}
