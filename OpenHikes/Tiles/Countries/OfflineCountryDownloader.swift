//
//  OfflineCountryDownloader.swift
//  OpenHikes
//
//  A country's files come down in a background `URLSession`, one request a
//  file, so a download carries on while the app is suspended and after the
//  system ends it. The session waits for Wi-Fi by itself: it is refused
//  cellular, expensive and constrained paths, as ``TileNetworkPolicy`` says of
//  every `.speculative` fetch.
//
//  Each finished file is moved into staging before its callback returns,
//  because the system deletes it after that, and ``OfflineCountries`` checks
//  and installs it. When the system wakes the app only to finish a download,
//  the app's scene hands the wake to
//  ``BackgroundCountryDownloader/handleBackgroundEvents()``, and the next
//  launch installs what landed.
//

import Foundation
import os
import Synchronization

nonisolated struct OfflineCountryDownloadKey: Hashable, Sendable {
    let country: String
    let build: String
    let role: OfflineCountryManifest.Role

    /// What the task is labelled with, so a relaunch knows what it carries.
    var taskDescription: String { [country, build, role.rawValue].joined(separator: " ") }

    init(country: String, build: String, role: OfflineCountryManifest.Role) {
        self.country = country
        self.build = build
        self.role = role
    }

    init?(taskDescription: String) {
        let parts = taskDescription.split(separator: " ").map(String.init)
        guard parts.count == 3, let kind = OfflineCountryManifest.Role(rawValue: parts[2]) else { return nil }
        self.init(country: parts[0], build: parts[1], role: kind)
    }

    var fileName: String { OfflineCountryManifest.File.name(area: country, build: build, role: role) }
}

/// One transfer of one file. The task tells it from an earlier transfer of the
/// same file, which has the same key (`OfflineCountryTransfers.swift`).
nonisolated struct OfflineCountryTransfer: Hashable, Sendable {
    let key: OfflineCountryDownloadKey
    /// The session task's `taskIdentifier`, which a background session keeps
    /// across a relaunch and gives no other task of its own.
    let task: Int
}

nonisolated enum OfflineCountryDownloadEvent: Sendable {
    /// It stopped, with resume data where the session kept any, and `cancelled`
    /// when that was asked for and nothing says it was the system that did.
    case failed(OfflineCountryTransfer, resumeData: Data?, cancelled: Bool)
    /// The file is whole in the staging directory, under its key's name.
    case finished(OfflineCountryTransfer)
    case wrote(OfflineCountryTransfer, Int64)

    /// `transfer` ended with no file, for `error` where the session gives one.
    /// The system's own cancel, the app closed in the app switcher included,
    /// carries its reason. One without is taken for the app's, heard by a later
    /// launch, unless this launch started the task
    /// (``OfflineCountries/handle(_:)``).
    static func stopped(_ transfer: OfflineCountryTransfer, by error: NSError?) -> Self {
        let info = error?.userInfo ?? [:]
        return .failed(
            transfer,
            resumeData: info[NSURLSessionDownloadTaskResumeData] as? Data,
            cancelled: error?.code == NSURLErrorCancelled && info[NSURLErrorBackgroundTaskCancelledReasonKey] == nil
        )
    }
}

@MainActor
protocol OfflineCountryDownloading: AnyObject {
    /// Where events go. Set once, by the model.
    var onEvent: ((OfflineCountryDownloadEvent) -> Void)? { get set }

    /// Starts bringing `key`'s file, and answers the task's identifier.
    @discardableResult func start(_ key: OfflineCountryDownloadKey, from url: URL, resumeData: Data?) -> Int
    func cancel(country: String)
    /// Stops the one file `key` names, and leaves its area's others running.
    func cancel(_ key: OfflineCountryDownloadKey)
    /// The files still coming down after a relaunch, with what each has written
    /// so far.
    func running() async -> [OfflineCountryDownloadKey: Int64]
}

@MainActor
final class BackgroundCountryDownloader: OfflineCountryDownloading {
    /// One per process: a background session's identifier may be open once.
    static let shared = BackgroundCountryDownloader()

    /// The scene names this to be woken for the session.
    nonisolated static let sessionIdentifier = (Bundle.main.bundleIdentifier ?? "OpenHikes") + ".offline-countries"

    var onEvent: ((OfflineCountryDownloadEvent) -> Void)?
    private let callbacks: SessionCallbacks
    private let session: URLSession
    /// The tasks this launch started, so a cancel reaches them at once. The
    /// session lists its tasks asynchronously, and a listing that answered
    /// after the same area was asked for again would cancel the new download
    /// too.
    private var started: [OfflineCountryDownloadKey: URLSessionDownloadTask] = [:]

    private init() {
        let configuration = URLSessionConfiguration.background(withIdentifier: Self.sessionIdentifier)
        configuration.allowsCellularAccess = false
        configuration.allowsExpensiveNetworkAccess = false
        configuration.allowsConstrainedNetworkAccess = false
        configuration.sessionSendsLaunchEvents = true
        // The hiker asked for it now, so the system is not to wait for a better
        // time of its own choosing.
        configuration.isDiscretionary = false
        configuration.httpAdditionalHeaders = ["User-Agent": TileCache.userAgent]
        let delegate = SessionCallbacks()
        callbacks = delegate
        session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
        delegate.deliver = { [weak self] event in
            onMainActor { self?.onEvent?(event) }
        }
    }

    @discardableResult func start(_ key: OfflineCountryDownloadKey, from url: URL, resumeData: Data?) -> Int {
        let task = resumeData.map { session.downloadTask(withResumeData: $0) } ?? session.downloadTask(with: url)
        task.taskDescription = key.taskDescription
        // Before the task runs, so its first callback finds it the file's
        // current transfer.
        callbacks.start(OfflineCountryTransfer(key: key, task: task.taskIdentifier))
        started = started.filter { $0.value.state != .completed }
        started[key] = task
        task.resume()
        return task.taskIdentifier
    }

    func cancel(country: String) {
        // First, so whatever any of its tasks says from now on is dropped.
        callbacks.cancel(country: country)
        cancelTasks { $0.country == country }
    }

    func cancel(_ key: OfflineCountryDownloadKey) {
        callbacks.cancel(key)
        cancelTasks { $0 == key }
    }

    private func cancelTasks(for isMeant: @escaping @Sendable (OfflineCountryDownloadKey) -> Bool) {
        for (key, task) in started where isMeant(key) {
            task.cancel()
            started[key] = nil
        }
        // What an earlier launch started, only the session can list.
        session.getAllTasks { [self] tasks in
            onMainActor { [self] in
                let current = Set(started.values.map(\.taskIdentifier))
                for task in tasks where !current.contains(task.taskIdentifier)
                    && task.taskDescription.flatMap(OfflineCountryDownloadKey.init).map(isMeant) == true {
                    task.cancel()
                }
            }
        }
    }

    func running() async -> [OfflineCountryDownloadKey: Int64] {
        let tasks = await session.allTasks
        var running: [OfflineCountryDownloadKey: Int64] = [:]
        for task in tasks where task.state == .running || task.state == .suspended {
            guard let key = task.taskDescription.flatMap(OfflineCountryDownloadKey.init) else { continue }
            running[key] = task.countOfBytesReceived
        }
        return running
    }

    /// Waits for the session to deliver what it has, for a launch the system
    /// made only to finish a download.
    func handleBackgroundEvents() async {
        await callbacks.eventsDelivered()
    }

    nonisolated private final class SessionCallbacks: NSObject, URLSessionDownloadDelegate, Sendable {
        private static let logger = Logger(subsystem: "OpenHikes", category: "OfflineCountries")
        private static let progressInterval: Duration = .milliseconds(500)
        private static let successRange = 200..<300

        private struct State {
            var deliver: (@Sendable (OfflineCountryDownloadEvent) -> Void)?
            /// Asked and recorded under the one lock, so a start or a cancel on
            /// the main actor comes wholly before or wholly after a callback.
            var transfers = OfflineCountryTransfers()
            var waiters: [CheckedContinuation<Void, Never>] = []
            var deliveredUnawaited = false
        }

        private let state = Mutex(State())

        var deliver: (@Sendable (OfflineCountryDownloadEvent) -> Void)? {
            get { state.withLock { $0.deliver } }
            set { state.withLock { $0.deliver = newValue } }
        }

        func start(_ transfer: OfflineCountryTransfer) {
            state.withLock { $0.transfers.start(transfer) }
        }

        func cancel(country: String) {
            state.withLock { $0.transfers.cancel(country: country) }
        }

        func cancel(_ key: OfflineCountryDownloadKey) {
            state.withLock { $0.transfers.cancel(key) }
        }

        private static func transfer(of task: URLSessionTask) -> OfflineCountryTransfer? {
            guard let key = task.taskDescription.flatMap(OfflineCountryDownloadKey.init) else { return nil }
            return OfflineCountryTransfer(key: key, task: task.taskIdentifier)
        }

        /// Puts the file at `location` at `staged`, over any file there.
        private static func move(_ location: URL, to staged: URL) throws {
            try FileManager.default.createDirectory(
                at: staged.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            if FileManager.default.fileExists(atPath: staged.path) {
                try FileManager.default.removeItem(at: staged)
            }
            try FileManager.default.moveItem(at: location, to: staged)
        }

        func eventsDelivered() async {
            await withCheckedContinuation { continuation in
                let delivered = state.withLock { state in
                    defer { state.deliveredUnawaited = false }
                    if !state.deliveredUnawaited { state.waiters.append(continuation) }
                    return state.deliveredUnawaited
                }
                if delivered { continuation.resume() }
            }
        }

        private func send(_ event: OfflineCountryDownloadEvent) {
            state.withLock { $0.deliver }?(event)
        }

        func urlSession(
            _ session: URLSession,
            downloadTask: URLSessionDownloadTask,
            didWriteData bytesWritten: Int64,
            totalBytesWritten: Int64,
            totalBytesExpectedToWrite: Int64
        ) {
            guard let transfer = Self.transfer(of: downloadTask) else { return }
            let now = ContinuousClock.now
            let due = state.withLock { $0.transfers.reports(transfer, at: now, every: Self.progressInterval) }
            if due { send(.wrote(transfer, totalBytesWritten)) }
        }

        func urlSession(
            _ session: URLSession,
            downloadTask: URLSessionDownloadTask,
            didFinishDownloadingTo location: URL
        ) {
            guard let transfer = Self.transfer(of: downloadTask) else { return }
            let key = transfer.key
            let status = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
            guard Self.successRange.contains(status) else {
                Self.logger.error("Country file \(key.taskDescription, privacy: .public): HTTP \(status)")
                return
            }
            // Where the model looks for it, whichever launch started the task.
            let staged = OfflineCountryStore.applicationSupport().stagingDirectory.appending(path: key.fileName)
            // Now or never: the system deletes `location` once this returns.
            // Moved under the lock, so neither a replacement starting nor a
            // cancel, after which the model deletes what was staged, falls
            // between the question and the move.
            do {
                let landed = try state.withLock { state in
                    try state.transfers.land(transfer) { try Self.move(location, to: staged) }
                }
                if landed { send(.finished(transfer)) }
            } catch {
                let reason = String(describing: error)
                Self.logger.error("Country file \(key.taskDescription, privacy: .public): \(reason, privacy: .public)")
            }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
            // A landed file's end has nothing more to say, and a replaced
            // task's says nothing of its replacement.
            guard let transfer = Self.transfer(of: task),
                  state.withLock({ $0.transfers.end(transfer) }) == .stopped
            else { return }
            send(.stopped(transfer, by: error as? NSError))
        }

        func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
            let waiters = state.withLock { state in
                defer { state.waiters = [] }
                state.deliveredUnawaited = state.waiters.isEmpty
                return state.waiters
            }
            waiters.forEach { $0.resume() }
        }
    }
}
