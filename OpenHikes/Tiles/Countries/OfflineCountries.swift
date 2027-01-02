//
//  OfflineCountries.swift
//  OpenHikes
//
//  The areas a hiker can download for the OpenHikes map, and the ones they
//  have. An area is a country, or a state or province of one of the few too big
//  for one download.
//
//  One owner, on the main actor. The list comes from the tile server's
//  manifest, kept on the device so it is there with no signal. Each file of a
//  download is checked against the manifest's SHA-256 before it is moved into
//  place (``OfflineCountryStore``), and an update deletes the old build only
//  once the new one is in. A download is an object of its own, so a progress
//  tick re-runs its row and nothing above it.
//
//  A switch changes no area already down (`OfflineCountries+Extras.swift`).
//  What every download takes and a build gained later does come unasked
//  (``bringGainedFiles()``).
//
//  What the index names is the area's whether or not the map can open it. A
//  file that will not open is offered again (``unopenable``), and opened again
//  each time the app comes to the front, so a failure that passes deletes
//  nothing. Only an area whose basemap opened is drawn, and counts as saved.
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

    /// What this launch has read of the index and of the downloads under way.
    enum Holdings: Equatable {
        /// Not yet, or not at all on a launch that keeps no archives.
        case unread
        case read
        /// One is kept and cannot be read, so nothing downloads until
        /// ``start()`` reads both: written over, the list would leave what it
        /// names to the next sweep.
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
    /// Counts the changes to what ``listed`` is read from. A screen keys what
    /// it works out from the list to this and not to the areas' codes, which a
    /// new build of an area keeps.
    private(set) var catalogRevision = 0
    /// Counts the changes to what ``storedByteCount()`` measures: which files
    /// the index names, and those files on the disk (``changingFiles(_:)``).
    /// The index's total will not do: a repair puts back a file it counted all
    /// along.
    private(set) var storedRevision = 0
    /// What is coming down, by area code.
    private(set) var downloads: [String: OfflineCountryDownload] = [:]
    /// Whether an area brings its zoom 15 too: *Extra Detail*.
    private(set) var includesDetail: Bool
    /// Whether an area brings its heights too: *Elevation Data*.
    private(set) var includesElevation: Bool
    private(set) var holdings = Holdings.unread
    /// The areas the launch may yet pick a download up for, until
    /// ``resumePending(_:)`` has reached each or the hiker has cancelled it.
    /// Such an area has no row in ``downloads``, though the session may be
    /// bringing its files. So nothing is started for it and its row offers
    /// nothing: a second transfer of a file would write over the first's, and
    /// what a tap deleted would be put back a moment later. Observed, so a row
    /// offers again once the launch has passed its area.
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
    /// Told after the map whenever the archives are opened anew, for the other
    /// readers of the downloads (`JunctionGuide.downloadsDidChange()`,
    /// `TrailDraftController.downloadsDidChange()`). Set by the composition
    /// root, which builds them after this.
    @ObservationIgnored var downloadsDidOpen: () -> Void = { /* nothing else reads them */ }
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let freeSpace: () -> Int64?
    /// Whether a staged file is the file the manifest names, to the byte. A
    /// suite can hold the answer back.
    @ObservationIgnored private let checksFile: @Sendable (OfflineCountryManifest.File, URL) async -> Bool
    /// What ``storedByteCount()`` measures the files with. A suite can hold the
    /// answer back.
    @ObservationIgnored let measuresFiles: @Sendable ([URL]) async -> Int64?
    /// The launch's sweep of what neither list names. A suite can hold it back.
    @ObservationIgnored private let sweepsFiles:
        @Sendable (OfflineCountryStore, [Record], [OfflineCountryStore.Pending]) async -> Void
    /// The read of the server's list under way, which a second caller waits
    /// for rather than going by the list before it.
    @ObservationIgnored private var listRead: Task<Void, Never>?
    /// Counts the openings of the archives, so an opening that finishes after
    /// a later one is dropped rather than put back over it.
    @ObservationIgnored private var archiveGeneration = 0
    /// Whether the launch is still picking up what was coming down, which
    /// ``bringGainedFiles()`` waits for: see ``recovering``.
    @ObservationIgnored private var isRecovering = false
    /// The files that stopped with no row to say so, for the launch's row or the
    /// next try to carry on from (``handle(_:)``).
    @ObservationIgnored private var stops: [OfflineCountryDownloadKey: OfflineCountryDownload.Stop] = [:]
    /// What came down in this launch and was not the file the list describes, so
    /// that none comes down again unasked at each read of the list.
    @ObservationIgnored private var wrongFiles: Set<OfflineCountryManifest.File> = []
    /// The launch's opening of the archives: see ``launchOpening(within:)``.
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
        },
        sweepsFiles: @escaping @Sendable (OfflineCountryStore, [Record], [OfflineCountryStore.Pending])
            async -> Void = { await OfflineCountries.sweep($0, keeping: $1, pending: $2) }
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
        self.sweepsFiles = sweepsFiles
        includesDetail = defaults?.isOn(.offlineCountriesDetail)
            ?? SettingsSwitch.offlineCountriesDetail.initial
        includesElevation = defaults?.isOn(.offlineCountriesElevation)
            ?? SettingsSwitch.offlineCountriesElevation.initial
        downloader?.onEvent = { [weak self] event in self?.handle(event) }
    }

    /// Whether this launch can list and download areas at all: it has a
    /// server, and the device's own lists are not ones it cannot read.
    var isAvailable: Bool { server != nil && holdings != .unreadable }

    /// Brings to every area down, and not coming down, the files every download
    /// takes that its build has gained on the list since. Never what a switch
    /// decides (``extend(_:)``).
    ///
    /// An area the server has a newer build of is left for its update, because
    /// the server deletes a build it has moved past. One with a file that would
    /// not open is left for the hiker's *Try Again*, which brings these too:
    /// here it would come down again unasked at every launch. So is one that
    /// gained a file in ``wrongFiles``, with all it gained: see
    /// ``begin(_:bringing:isAsked:)``.
    private func bringGainedFiles() {
        guard !isRecovering else { return }
        for record in installed.values where downloads[record.country.id] == nil {
            // What a launch left staged of a build the server has moved past.
            if update(for: record.country.id) != nil { cancel(record.country.id) }
            guard !needsRepair(record.country.id), let listed = offeredBuild(of: record) else { continue }
            let gained = Self.gained(by: listed, since: record)
            if !gained.isEmpty, wrongFiles.isDisjoint(with: gained) { begin(listed, bringing: gained, isAsked: false) }
        }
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
            // Before anything is brought, or a relaunch could go by a list
            // without the files its downloads name.
            await Self.cache(manifest, in: store)
            // A build already down may name a file it did not.
            bringGainedFiles()
        } catch {
            Self.logger.error("Country list: \(String(describing: error), privacy: .public)")
            listPhase = .failed
        }
    }

    // MARK: - Downloads

    /// Starts `country`, or its update: see ``filesToFetch(for:)``.
    func download(_ country: Country) {
        begin(country, bringing: filesToFetch(for: country))
    }

    /// Starts a download of `files`, some or all of `country`'s. A refusal is
    /// shown on its row, or, where the hiker did not ask for it (`isAsked`),
    /// changes nothing: the area is down, and its row goes on saying so.
    ///
    /// Of an area already down as that build, `files` holds every file
    /// ``gained(by:since:)`` names, whatever else it holds: the area's record
    /// takes the entry once they land, and would name a file never brought.
    func begin(_ country: Country, bringing files: [OfflineCountryManifest.File], isAsked: Bool = true) {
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
        // And what landed of a download ``resumePending(_:)`` left no row.
        for file in files where store.isStaged(file) { download.landed(file) }
        let refusal = enlist(download, under: decision)
        guard isAsked || refusal == nil else { return }
        downloads[country.id] = download
        if let refusal {
            download.set(.failed(refusal))
            return
        }
        if let previous { abandon(previous, besides: download) }
        // A file a transfer is still out for is left to it: a sibling's failure
        // is what this retries.
        for file in files {
            let progress = download.progress(of: file.role)
            guard !progress.isStaged, !progress.isInFlight else { continue }
            let key = Self.key(country, file)
            let stop = stops.removeValue(forKey: key)
            let task = downloader.start(
                key,
                from: server.url(of: file),
                resumeData: progress.resumeData ?? stop?.resumeData
            )
            download.began(file.role, transfer: task)
        }
        if download.isStaged {
            Task { await finish(download) }
        }
    }

    /// Names `download` on the list of downloads under way, or answers why it
    /// cannot start now. No transfer starts before the list names it: a relaunch
    /// picks up only what that list names, and sweeps the staged files of the
    /// rest.
    private func enlist(_ download: OfflineCountryDownload, under decision: TileNetworkDecision) -> Failure? {
        if decision.reason == "low-power-mode" || decision.reason == "thermal" { return .conserving }
        let country = download.country
        // Room for what has yet to come down, of this area and of the others.
        let needed = download.remainingBytes + bytesOwed(besides: country.id) + Self.spareBytes
        if let free = freeSpace(), free < needed { return .space }
        // A failed write leaves the list naming whatever an earlier try has
        // out, and Try Again writes it once there is room.
        let isListed = writePending { pending in
            pending.removeAll { $0.country.id == country.id }
            pending.append(OfflineCountryStore.Pending(country: country, roles: download.files.map(\.role)))
        }
        return isListed ? nil : .space
    }

    /// Stops `id`'s download and keeps nothing it brought. An area in
    /// ``recovering`` has no row, so the list of downloads under way says
    /// whether there is one.
    ///
    /// **Taken off that list first, or not stopped at all.** Where the list
    /// cannot be written, or read, it still names the download, and the next
    /// launch would bring back as failed a row whose staged files this had
    /// deleted. So a refusal stops and deletes nothing, and Cancel can be tried
    /// again. Answers whether the download is stopped, as one never started
    /// always is.
    @discardableResult func cancel(_ id: String) -> Bool {
        // A list that cannot be read may name it, so the write below is tried,
        // and refused.
        let (waiting, mayBeListed) = switch store.downloadsUnderWay() {
        case .holding(let pending): (pending.filter { $0.country.id == id }, pending.contains { $0.country.id == id })
        case .unreadable: ([OfflineCountryStore.Pending](), true)
        }
        guard downloads[id] != nil || !waiting.isEmpty else { return true }
        if mayBeListed, !writePending({ $0.removeAll { $0.country.id == id } }) { return false }
        recovering.remove(id)
        stops = stops.filter { $0.key.country != id }
        let download = downloads.removeValue(forKey: id)
        downloader?.cancel(country: id)
        let files = (download?.files ?? []) + waiting.flatMap(\.files)
        for staged in Set(files.map(store.stagedURL(for:))) {
            try? FileManager.default.removeItem(at: staged)
        }
        return true
    }

    /// Deletes a downloaded area. A download still under way for it goes first:
    /// landing later, it would put back an area with none of its other files.
    /// So an area whose download cannot be stopped stays until it can.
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
        case let .finished(transfer):
            guard let download = download(for: transfer),
                  let file = download.files.first(where: { $0.role == transfer.key.role })
            else { return }
            download.landed(file)
            if download.isStaged {
                Task { await finish(download) }
            } else if !download.hasFailed, !download.isBringing {
                // The rest was lost, and nobody asked for it.
                endQuietly(download)
                bringGainedFiles()
            }
        case let .failed(transfer, resumeData, cancelled):
            let download = download(for: transfer)
            // The app's own cancel of a task this launch started never gets here
            // (`OfflineCountryTransfers.swift`).
            guard !cancelled || download?.progress(of: transfer.key.role).transfer == transfer.task else { return }
            if let download {
                download.stopped(transfer.key.role, resumeData: resumeData)
                fail(download, for: .connection)
            } else if holdings != .read || recovering.contains(transfer.key.country) {
                // The session can say so before the launch has made the row.
                stops[transfer.key] = OfflineCountryDownload.Stop(resumeData: resumeData)
            }
        }
    }

    /// The download a transfer is for: of its area and build, asking for its
    /// file, and by that transfer, because the events of one that was stopped
    /// can still arrive (`OfflineCountryTransfers.swift`).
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
    /// **Only while it is still the area's download.** Each check is a wait of
    /// seconds, over which the hiker can cancel this try and start another of
    /// the same build, which stages its files at the same paths. A check that
    /// resumes for a try no longer current touches nothing.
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
                download.forget(file.role)
                wrongFiles.insert(file)
                fail(download, for: .damaged)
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
        // Each was checked whole just now; another build's are gone.
        forgetUnopenable(sameBuild ? download.files.map(\.role) : OfflineCountryManifest.Role.allCases, of: country.id)
        writePending { $0.removeAll { $0.country.id == country.id } }
        bringGainedFiles()
    }

    /// Fails a download whose files could not be moved into place, or named by
    /// the index once they were. What went back to staging is installed from
    /// there by the next try, and what did not is asked for again.
    private func stopInstalling(_ download: OfflineCountryDownload) {
        for file in download.files where !store.isStaged(file) {
            download.forget(file.role)
        }
        fail(download, for: .space)
    }
}

// MARK: - A failure

extension OfflineCountries {
    /// Says on its row that `download` failed, or, where the hiker asked for
    /// none of it, takes the row away once nothing more of it is coming: the
    /// area is down, and its row goes back to saying so. The next read of the
    /// list asks for the rest, and never this, or a server that fails would be
    /// asked without end.
    private func fail(_ download: OfflineCountryDownload, for failure: Failure) {
        guard isUnasked(download.files, of: download.country) else {
            download.set(.failed(failure))
            return
        }
        if !download.isBringing { endQuietly(download) }
    }

    /// Takes away the row of `download`, and leaves its entry on the list of
    /// downloads under way, which keeps what landed from the sweep.
    private func endQuietly(_ download: OfflineCountryDownload) {
        for file in download.files {
            guard let data = download.progress(of: file.role).resumeData else { continue }
            stops[Self.key(download.country, file)] = OfflineCountryDownload.Stop(resumeData: data)
        }
        downloads[download.country.id] = nil
    }
}

// MARK: - A try that asks for less

extension OfflineCountries {
    /// Stops what `previous`, the failed try `download` replaces, was bringing
    /// that `download` does not ask for, and deletes what it had staged of it.
    /// One file failing stops none of a download's others, so such a transfer
    /// can still be out.
    ///
    /// Called only once the list of downloads under way names `download` alone:
    /// stopped while a list still named it, a relaunch would bring it back as a
    /// download that failed.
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
    /// ``storedRevision`` on after it, whether or not it went through: an
    /// install that fails has still moved and deleted files.
    private func changingFiles<Result>(_ change: () throws -> Result) rethrows -> Result {
        defer { storedRevision &+= 1 }
        return try change()
    }

    /// Writes ``installed`` as the index, or puts back `previous` when the
    /// write fails. A caller then deletes nothing: a file is never deleted
    /// while the index on disk still names it.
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

    /// Changes the list of downloads under way, and says whether the change is
    /// on disk. It never writes over a list that is kept and cannot be read,
    /// which would leave what that list names to the sweep.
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
    /// Turns *Extra Detail* on or off, for the downloads started from now on.
    func setIncludesDetail(_ isOn: Bool) {
        guard isOn != includesDetail else { return }
        includesDetail = isOn
        defaults?.set(isOn, forKey: SettingsSwitch.offlineCountriesDetail.key)
    }

    /// Turns *Elevation Data* on or off, on *Extra Detail*'s terms.
    func setIncludesElevation(_ isOn: Bool) {
        guard isOn != includesElevation else { return }
        includesElevation = isOn
        defaults?.set(isOn, forKey: SettingsSwitch.offlineCountriesElevation.key)
    }

    /// Deletes `files`, what a switch no longer asks for, from the area
    /// `record` is of. Answers whether the index on disk says so. Only
    /// ``trim(_:)`` calls it, for the hiker's tap.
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
    /// Stands `records` in for the index, for a UI scenario's launch: an area
    /// on the device with no file behind it.
    func seed(installed records: [Record]) {
        installed = Dictionary(records.map { ($0.country.id, $0) }, uniquingKeysWith: { first, _ in first })
    }
}
#endif

// MARK: - The archives

extension OfflineCountries {
    /// Opens the archives of what is installed now, off the main actor, and
    /// hands them to the map. Of two openings at once only the later is handed
    /// over, whichever finishes first. It is counted here and not in the task,
    /// so that an earlier one finishing before the task runs is dropped
    /// already.
    @discardableResult private func reopenArchives(tellsReaders: Bool = true) -> Task<Void, Never>? {
        guard let archives else { return nil }
        archiveGeneration += 1
        let generation = archiveGeneration
        let records = Array(installed.values)
        return Task {
            let opened = await Self.open(records, in: store)
            guard generation == archiveGeneration else { return }
            unopenable = opened.unopenable
            archives.replace(with: opened.countries)
            if tellsReaders {
                archivesDidChange()
                downloadsDidOpen()
            }
            launchOpened.open()
        }
    }

    /// Forgets that the files in `roles` of the area `id` would not open: they
    /// are gone, or checked whole since.
    private func forgetUnopenable(_ roles: [OfflineCountryManifest.Role], of id: String) {
        guard let failed = unopenable[id] else { return }
        let left = failed.subtracting(roles)
        unopenable[id] = left.isEmpty ? nil : left
    }
}

// MARK: - Launch

extension OfflineCountries {
    /// Opens what is downloaded, picks up what was coming down, and sweeps what
    /// nothing owns. Once a launch, unless the index or the list of downloads
    /// is there and cannot be read: then nothing is opened, resumed, swept or
    /// downloaded, because what a launch cannot read it cannot call unowned.
    /// The model asks again each time a scene becomes active, by when a device
    /// locked since it restarted has been unlocked. Once started, it opens the
    /// archives again where one would not open.
    func start() async {
        guard archives != nil else { return }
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
        store.restage(waiting, keeping: records)
        isRecovering = true
        // In the one turn with the areas, so no row offers anything between its
        // area being listed and being held for the launch.
        recovering = Set(waiting.map(\.country.id))
        installed = Dictionary(records.map { ($0.country.id, $0) }, uniquingKeysWith: { first, _ in first })
        // Megabytes of outlines, so read off the main actor; and a list fetched
        // while it was read is newer.
        if let cached = await Self.cachedManifest(in: store), listPhase != .loaded {
            offered = cached.readableCountries
        }
        await reopenArchives(tellsReaders: !records.isEmpty)?.value
        await resumePending(waiting)
        recovering = []
        // After the recovery, which may have installed what landed while the
        // app was away: the records from before it do not name that.
        if case let .holding(stillWaiting) = store.downloadsUnderWay() {
            await sweepsFiles(store, Array(installed.values), stillWaiting)
        }
        isRecovering = false
        bringGainedFiles()
    }

    /// Whether `entry` is a download the index has already installed: its
    /// build, with every file it asked for, none of them staged, coming down or
    /// refused by this launch's opening.
    ///
    /// The install writes the index before it takes the entry off the list, so
    /// a launch after an interruption between the two finds both. Picked up,
    /// the entry would come back as a failed download of an area already drawn.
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
                && !store.isStaged(file)
        }
    }

    /// Picks up what `pending`, read as the launch began, names. The hiker can
    /// cancel or delete one of its areas before its turn, so each entry is read
    /// again first, and one no longer on the list is left alone. So is one the
    /// hiker cancelled and asked for again, which the list names anew: only
    /// that download knows the tasks it started
    /// (``OfflineCountryDownload/isCurrent(_:for:)``).
    private func resumePending(_ pending: [OfflineCountryStore.Pending]) async {
        guard !pending.isEmpty else { return }
        let listed = await downloader?.running() ?? [:]
        for entry in pending {
            // Reached: from here its area has its row, or is nobody's.
            defer { recovering.remove(entry.country.id) }
            guard store.pending().contains(entry),
                  downloads[entry.country.id]?.hasStartedTransfers != true
            else { continue }
            // Less what has stopped since the session listed it: the areas before
            // this one can have taken seconds to check.
            let running = listed.filter { stops[$0.key] == nil }
            if isAlreadyInstalled(entry, running: running) {
                // Where the list refuses the write, the area is drawn either
                // way, and the next launch asks again.
                writePending { $0.removeAll { $0 == entry } }
                continue
            }
            let country = entry.country
            let missing = entry.files.filter { !store.isStaged($0) }
            // No row says that a file nobody asked for was lost. Its entry
            // keeps what landed from the sweep, and ``bringGainedFiles()`` asks
            // for the rest: now, or once what is still coming has landed.
            let isQuiet = !missing.isEmpty && isUnasked(entry.files, of: entry.country)
            if isQuiet, missing.allSatisfy({ running[Self.key(country, $0)] == nil }) { continue }
            let download = OfflineCountryDownload(country: country, files: entry.files, phase: .downloading)
            downloads[country.id] = download
            for file in entry.files {
                if store.isStaged(file) {
                    download.landed(file)
                } else if let written = running[Self.key(country, file)] {
                    download.began(file.role)
                    download.wrote(written, of: file.role)
                } else if !isQuiet {
                    let stop = stops.removeValue(forKey: Self.key(country, file))
                    download.stopped(file.role, resumeData: stop?.resumeData)
                    download.set(.failed(.connection))
                }
            }
            if download.isStaged { await finish(download) }
        }
    }
}
