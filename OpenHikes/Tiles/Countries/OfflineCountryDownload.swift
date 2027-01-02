//
//  OfflineCountryDownload.swift
//  OpenHikes
//
//  One area's download in progress: how far each of its files has come, and
//  what the session handed back to resume it from. An object of its own,
//  observed by its row alone (*Render isolation, in practice* in AGENTS.md).
//  Only ``OfflineCountries`` changes it.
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
    /// The whole area, or only what is asked of one already down.
    let files: [OfflineCountryManifest.File]
    private(set) var phase: Phase
    private(set) var writtenBytes: Int64 = 0

    @ObservationIgnored private var filesProgress: [OfflineCountryManifest.Role: Progress] = [:]

    struct Progress {
        var writtenBytes: Int64 = 0
        /// Whether it is whole in the staging directory, still to be checked.
        var isStaged = false
        /// What the session kept of it when it stopped part of the way.
        var resumeData: Data?
        /// Whether a transfer is still out for it, which trying again after
        /// another file failed leaves to it.
        var isInFlight = false
        /// The session task this launch started for it, whose events alone are
        /// the file's (`OfflineCountryTransfers.swift`). A file with none,
        /// picked up from an earlier launch, takes its events as they come.
        var transfer: Int?
    }

    /// How a file stopped part of the way: with what the session kept of it, if
    /// anything.
    struct Stop {
        let resumeData: Data?
    }

    init(country: OfflineCountryManifest.Country, files: [OfflineCountryManifest.File], phase: Phase) {
        self.country = country
        self.files = files
        self.phase = phase
    }

    var byteCount: Int64 { files.reduce(0) { $0 + $1.byteCount } }

    /// What has yet to come down, which is the room it still needs.
    var remainingBytes: Int64 { max(byteCount - writtenBytes, 0) }

    /// The room it is still taking. Once it has failed, that is what the
    /// transfers still out for it are bringing: one file failing stops none of
    /// the others.
    var owedBytes: Int64 {
        guard hasFailed else { return remainingBytes }
        return files.reduce(0) { owed, file in
            let come = progress(of: file.role)
            return come.isInFlight ? owed + max(file.byteCount - come.writtenBytes, 0) : owed
        }
    }

    var fraction: Double {
        byteCount > 0 ? min(Double(writtenBytes) / Double(byteCount), 1) : 0
    }

    var hasDetail: Bool { files.contains(where: \.role.isDetail) }

    var hasElevation: Bool { files.contains(where: \.role.isElevation) }

    var hasFailed: Bool {
        if case .failed = phase { return true }
        return false
    }

    var isStaged: Bool { files.allSatisfy { progress(of: $0.role).isStaged } }

    /// Whether a transfer is still out for any of its files.
    var isBringing: Bool { filesProgress.values.contains(where: \.isInFlight) }

    func progress(of role: OfflineCountryManifest.Role) -> Progress {
        filesProgress[role] ?? Progress()
    }

    func set(_ phase: Phase) {
        self.phase = phase
    }

    /// Takes over what an earlier try at the same build got down of the same
    /// files.
    func resume(from previous: OfflineCountryDownload) {
        guard previous.country == country else { return }
        let roles = Set(files.map(\.role))
        filesProgress = previous.filesProgress.filter { roles.contains($0.key) }
        sumWritten()
    }

    /// A transfer is out for the file in `role`: the session task `task`, or,
    /// when `nil`, one an earlier launch started.
    func began(_ role: OfflineCountryManifest.Role, transfer task: Int? = nil) {
        change(role) { file in
            file.isInFlight = true
            file.transfer = task
        }
    }

    /// Whether an event from the session task `task` is about this download's
    /// transfer of the file in `role`.
    func isCurrent(_ task: Int, for role: OfflineCountryManifest.Role) -> Bool {
        progress(of: role).transfer.map { $0 == task } ?? true
    }

    /// Whether this launch started a transfer for any of its files.
    var hasStartedTransfers: Bool { filesProgress.values.contains { $0.transfer != nil } }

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

    /// The file in `role` stopped. Without resume data nothing of it is left,
    /// and the next try brings all of it again.
    func stopped(_ role: OfflineCountryManifest.Role, resumeData data: Data?) {
        change(role) { file in
            file.isInFlight = false
            file.resumeData = data
            if data == nil { file.writtenBytes = 0 }
        }
        phase = .failed(.connection)
    }

    /// The file in `role` came down and is not the one the manifest describes.
    func discard(_ role: OfflineCountryManifest.Role) {
        forget(role)
        phase = .failed(.damaged)
    }

    /// Nothing of the file in `role` is left where it was staged, so the next
    /// try asks for all of it. Its transfer stays the one its events are taken
    /// from.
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
