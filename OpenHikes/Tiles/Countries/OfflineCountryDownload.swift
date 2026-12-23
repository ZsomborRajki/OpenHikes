//
//  OfflineCountryDownload.swift
//  OpenHikes
//
//  One area's download in progress: the files it is for — the whole area,
//  or only what the hiker asked to add to one already down — how far it
//  has come, which are whole in the staging directory, and what the session
//  handed back to resume the rest from. An object of its own, observed by
//  its row alone, so a progress tick re-runs that row and nothing above it
//  (*Render isolation, in practice* in AGENTS.md). ``OfflineCountries`` owns
//  every one and is the only caller of what changes it.
//

import Foundation
import Observation

@MainActor
@Observable
final class OfflineCountryDownload {
    enum Phase: Equatable {
        /// Started, with no Wi-Fi to come down over yet.
        case waitingForWiFi
        case downloading
        /// Every file is down, and its SHA-256 is being checked.
        case checking
        case failed(OfflineCountries.Failure)
    }

    let country: OfflineCountryManifest.Country
    /// What it brings down.
    let files: [OfflineCountryManifest.File]
    private(set) var phase: Phase
    private(set) var writtenBytes: Int64 = 0

    /// What has come of each file, by its role.
    @ObservationIgnored private var filesProgress: [OfflineCountryManifest.Role: Progress] = [:]

    /// How far one file has come.
    struct Progress {
        var writtenBytes: Int64 = 0
        /// Whether it is whole in the staging directory, waiting to be
        /// checked.
        var isStaged = false
        /// What the session kept of it when it stopped part of the way.
        var resumeData: Data?
        /// Whether a transfer is still out for it, which trying again after
        /// another file failed leaves to it rather than asking for twice.
        var isInFlight = false
        /// The session task this launch started for it, whose events are
        /// the file's. Another task's are a transfer it replaced, after a
        /// cancel and a new download of the same build. A file with none,
        /// picked up from an earlier launch, takes its transfer's events as
        /// they come.
        var transfer: Int?
    }

    init(country: OfflineCountryManifest.Country, files: [OfflineCountryManifest.File], phase: Phase) {
        self.country = country
        self.files = files
        self.phase = phase
    }

    nonisolated deinit { /* intentionally empty */ }

    /// What it costs, in bytes.
    var byteCount: Int64 { files.reduce(0) { $0 + $1.byteCount } }

    /// What has yet to come down, which is the room it still needs: the
    /// rest is on the volume already.
    var remainingBytes: Int64 { max(byteCount - writtenBytes, 0) }

    /// The room it is still taking: what has yet to come down while it
    /// runs, and once it has failed, what the transfers still out for it
    /// are bringing, because one file failing stops none of the others.
    var owedBytes: Int64 {
        guard hasFailed else { return remainingBytes }
        return files.reduce(0) { owed, file in
            let come = progress(of: file.role)
            return come.isInFlight ? owed + max(file.byteCount - come.writtenBytes, 0) : owed
        }
    }

    /// How much of it has come down, from 0 to 1.
    var fraction: Double {
        byteCount > 0 ? min(Double(writtenBytes) / Double(byteCount), 1) : 0
    }

    /// Whether it brings zoom 15.
    var hasDetail: Bool { files.contains(where: \.role.isDetail) }

    /// Whether it brings the heights.
    var hasElevation: Bool { files.contains(where: \.role.isElevation) }

    var hasFailed: Bool {
        if case .failed = phase { return true }
        return false
    }

    /// Whether every one of its files is down.
    var isStaged: Bool { files.allSatisfy { progress(of: $0.role).isStaged } }

    /// How far the file in `role` has come.
    func progress(of role: OfflineCountryManifest.Role) -> Progress {
        filesProgress[role] ?? Progress()
    }

    func set(_ phase: Phase) {
        self.phase = phase
    }

    /// Takes over what an earlier try at the same build got down of the
    /// same files, so trying again asks only for the rest.
    func resume(from previous: OfflineCountryDownload) {
        guard previous.country == country else { return }
        let roles = Set(files.map(\.role))
        filesProgress = previous.filesProgress.filter { roles.contains($0.key) }
        sumWritten()
    }

    /// A transfer is out for the file in `role`: the session task `task`,
    /// or one an earlier launch started, when `nil`.
    func began(_ role: OfflineCountryManifest.Role, transfer task: Int? = nil) {
        change(role) { file in
            file.isInFlight = true
            file.transfer = task
        }
    }

    /// Whether an event from the session task `task` is about this
    /// download's transfer of the file in `role`.
    func isCurrent(_ task: Int, for role: OfflineCountryManifest.Role) -> Bool {
        progress(of: role).transfer.map { $0 == task } ?? true
    }

    /// Whether this launch started a transfer for any of its files, which
    /// only this download knows the task of.
    var hasStartedTransfers: Bool { filesProgress.values.contains { $0.transfer != nil } }

    /// `bytes` of the file in `role` have come down so far.
    func wrote(_ bytes: Int64, of role: OfflineCountryManifest.Role) {
        change(role) { $0.writtenBytes = bytes }
        if phase == .waitingForWiFi { phase = .downloading }
    }

    /// `file` is whole in the staging directory.
    func landed(_ file: OfflineCountryManifest.File) {
        change(file.role) { landed in
            landed.isInFlight = false
            landed.isStaged = true
            landed.writtenBytes = file.byteCount
        }
    }

    /// The file in `role` stopped, with what to resume it from where the
    /// session kept any. Where it kept none, nothing of the file is left,
    /// and the next try brings all of it again.
    func stopped(_ role: OfflineCountryManifest.Role, resumeData data: Data?) {
        change(role) { file in
            file.isInFlight = false
            file.resumeData = data
            if data == nil { file.writtenBytes = 0 }
        }
        phase = .failed(.connection)
    }

    /// The file in `role` came down and is not the one the manifest
    /// describes, so it is asked for again from the start.
    func discard(_ role: OfflineCountryManifest.Role) {
        forget(role)
        phase = .failed(.damaged)
    }

    /// Nothing of the file in `role` is left where it was staged, so the
    /// next try asks for all of it, rather than checking a path with no
    /// file at it. Its transfer stays the one its events are taken from.
    func forget(_ role: OfflineCountryManifest.Role) {
        change(role) { $0 = Progress(transfer: $0.transfer) }
    }

    private func change(_ role: OfflineCountryManifest.Role, by change: (inout Progress) -> Void) {
        change(&filesProgress[role, default: Progress()])
        sumWritten()
    }

    private func sumWritten() {
        writtenBytes = filesProgress.values.reduce(0) { $0 + $1.writtenBytes }
    }
}
