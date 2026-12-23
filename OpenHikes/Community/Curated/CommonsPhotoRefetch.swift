//
//  CommonsPhotoRefetch.swift
//  OpenHikes
//
//  A saved hike's Wikimedia Commons photographs, downloaded again where this
//  device does not hold their files. Mirroring carries a photograph's row and
//  not its pixels, and a Commons copy is the one kind something else still
//  holds.
//
//  Asked where the picture is shown, never for a list, and not over Low Data
//  Mode.
//
//  **The same picture, or none.** A file on Commons can be overwritten under
//  its name, and a copy's credit describes the revision the hiker saw. So a
//  copy that kept its SHA-1 is downloaded as that revision or not at all, and
//  one that kept none only while Commons credits the file exactly as the copy
//  does. See ``CommonsCopy``. The credit is never rewritten: a Creative Commons
//  license cannot be taken back from a copy already made.
//
//  **One question at a time**, through ``CommonsRequestGate``. A strip asks for
//  every tile at once, so each question takes every name waiting, as many as
//  fit (``CommonsPhotoQuery/imageInfoCount(fitting:)``). A copy Commons refused
//  is not asked about again in the launch.
//

import DequeModule
import Foundation
import OpenHikesData
import os

/// What a saved copy of a Commons photograph says about the file it came from:
/// the name it is asked for by, and what tells its picture from a later one.
nonisolated struct CommonsCopy: Hashable, Sendable {
    /// Which revision of a file is this copy's picture.
    enum Revision: Equatable {
        /// The file's current one.
        case current
        /// An earlier one, by its SHA-1.
        case earlier(String)
        /// None that can be told to be: a copy with no hash, which Commons no
        /// longer credits as the copy does.
        case unlike
    }

    var title: String
    var fileSHA1: String?
    var author: String?
    var licenseName: String

    init(title: String, fileSHA1: String?, author: String?, licenseName: String) {
        self.title = title
        self.fileSHA1 = fileSHA1
        self.author = author
        self.licenseName = licenseName
    }

    /// The copy `photo` is, or `nil` for a photograph that is no copy of a
    /// Commons file.
    init?(_ photo: HikePhoto) {
        guard let license = photo.license,
              let name = CommonsPhotoQuery.fileTitle(of: license.sourceURL)
        else { return nil }
        self.init(
            title: name,
            fileSHA1: license.fileSHA1,
            author: photo.importedAuthorName,
            licenseName: license.name
        )
    }

    /// Which revision of `file`, as Commons describes it now, is this copy's
    /// picture.
    func revision(in file: CommonsFile) -> Revision {
        if let fileSHA1 {
            return file.credit.license.fileSHA1 == fileSHA1 ? .current : .earlier(fileSHA1)
        }
        return file.credit.author == author && file.credit.license.name == licenseName ? .current : .unlike
    }
}

/// Wikimedia Commons, asked for saved copies' pictures. An actor, because names
/// wait in it for the next question while one is out.
actor CommonsPhotoRefetch {
    /// The seam a suite replaces.
    typealias Transport = WikimediaSession.Transport

    /// Who is waiting for what Commons says about one name.
    private typealias Waiters = [CheckedContinuation<CommonsAnswer<CommonsFile>, Never>]

    private static let logger = Logger(subsystem: "OpenHikes", category: "HikePhotos")

    private let transport: Transport
    private let gate: CommonsRequestGate
    /// The names the next question asks about, in the order they were asked
    /// for, with who is waiting on each.
    private var queued: Deque<String> = []
    private var waiting: [String: Waiters] = [:]
    /// The names in the question that is out now, with who is waiting on each,
    /// those who asked since included.
    private var asking: [String: Waiters] = [:]
    /// Names Commons said no to in this launch.
    private var refused: Set<String> = []
    /// Copies refused in this launch for what the file is now rather than for
    /// its name: a credit that no longer fits, or a revision that is gone.
    private var refusedCopies: Set<CommonsCopy> = []
    private var isAsking = false
    /// Thumbnails on their way, so that two views showing one picture fetch it
    /// once.
    private var downloading: [URL: Task<CommonsAnswer<Data>, Never>] = [:]
    /// The turns thumbnails take to come down. A strip flicked past dozens of
    /// missing copies would otherwise ask for all of them at once, because no
    /// download stops when its tile scrolls away. Never ``gate``, which is the
    /// Action API's.
    private let downloadTurns = CommonsRequestGate(permits: WikimediaCommonsSource.parallelDownloads)

    /// - Parameter gate: The app's own when `nil` and this reaches the network,
    ///   and one of its own for a suite's transport.
    init(transport: Transport? = nil, gate: CommonsRequestGate? = nil) {
        self.gate = gate ?? .forSource(reachingNetwork: transport == nil)
        self.transport = transport ?? WikimediaSession.transport
    }

    /// The picture of `copy`: the revision it was made from, or nothing. Not
    /// cut short by a cancellation, because the file is kept and a tile
    /// scrolled away finds it there the next time.
    func picture(of copy: CommonsCopy) async -> CommonsAnswer<Data> {
        guard !refusedCopies.contains(copy) else { return .refused }
        let answer = await freshPicture(of: copy)
        if answer == .refused { refusedCopies.insert(copy) }
        return answer
    }

    /// How many asks are waiting on `title`'s answer, for a suite to wait on.
    func waiterCount(for title: String) -> Int {
        (waiting[title]?.count ?? 0) + (asking[title]?.count ?? 0)
    }

    /// How many thumbnails are waiting for a turn, for a suite to wait on.
    var downloadsWaitingForTurn: Int {
        get async { await downloadTurns.waitingCount }
    }
}

// MARK: - The questions

private extension CommonsPhotoRefetch {
    func freshPicture(of copy: CommonsCopy) async -> CommonsAnswer<Data> {
        await details(ofFileTitled: copy.title).then { file in
            switch copy.revision(in: file) {
            case .current:
                await download(file.thumbnailURL)
            case .unlike:
                .refused
            case .earlier(let sha1):
                await thumbnail(ofFileTitled: copy.title, revision: sha1).then { await download($0) }
            }
        }
    }

    /// What Commons says about the file named `title`, from the next
    /// question asked.
    func details(ofFileTitled title: String) async -> CommonsAnswer<CommonsFile> {
        guard !refused.contains(title) else { return .refused }
        return await withCheckedContinuation { continuation in
            if asking[title] != nil {
                asking[title]?.append(continuation)
                return
            }
            if waiting[title] == nil { queued.append(title) }
            waiting[title, default: []].append(continuation)
            guard !isAsking else { return }
            isAsking = true
            Task { await askWhileAnyWait() }
        }
    }

    /// Asks about every name waiting, a batch at a time, until none is.
    func askWhileAnyWait() async {
        while !queued.isEmpty {
            // No question holds more than a batch, so only that much of the
            // backlog is measured.
            let front = Array(queued.prefix(CommonsPhotoQuery.imageInfoBatch))
            let titles = Array(front.prefix(CommonsPhotoQuery.imageInfoCount(fitting: front)))
            queued.removeFirst(titles.count)
            for title in titles {
                asking[title] = waiting.removeValue(forKey: title) ?? []
            }
            let files = await files(named: titles)
            for title in titles {
                if files[title] == .refused { refused.insert(title) }
                for continuation in asking.removeValue(forKey: title) ?? [] {
                    continuation.resume(returning: files[title] ?? .unanswered)
                }
            }
        }
        isAsking = false
    }

    /// What Commons said about each of `titles`, and nothing for a name to ask
    /// about again.
    func files(named titles: [String]) async -> [String: CommonsAnswer<CommonsFile>] {
        do {
            let data = try await asked(CommonsPhotoQuery.imageInfo(ofFilesTitled: titles))
            return try CommonsPhotoQuery.files(named: titles, from: data)
        } catch {
            Self.logger.info(
                "Asking Commons for saved photographs failed: \(error.publicLogText, privacy: .public)"
            )
            return [:]
        }
    }

    /// The thumbnail of the revision of `title` whose SHA-1 is `sha1`.
    func thumbnail(ofFileTitled title: String, revision sha1: String) async -> CommonsAnswer<URL> {
        do {
            let data = try await asked(CommonsPhotoQuery.revisions(ofFileTitled: title))
            return try CommonsPhotoQuery.thumbnail(ofRevision: sha1, from: data)
        } catch {
            Self.logger.info(
                "Asking Commons for an earlier revision failed: \(error.publicLogText, privacy: .public)"
            )
            return .unanswered
        }
    }

    /// One Action API request's body, in its turn at the gate.
    func asked(_ request: URLRequest) async throws -> Data {
        try await gate.run { [transport] in
            let (data, statusCode) = try await transport(request)
            return try CommonsPhotoQuery.body(of: data, statusCode: statusCode)
        }
    }

    /// The thumbnail at `url`, fetched once however many ask for it at once.
    func download(_ url: URL) async -> CommonsAnswer<Data> {
        if let running = downloading[url] { return await running.value }
        let task = Task { await downloadInTurn(url) }
        downloading[url] = task
        let answer = await task.value
        downloading[url] = nil
        return answer
    }

    func downloadInTurn(_ url: URL) async -> CommonsAnswer<Data> {
        await downloadTurns.run { [transport] in
            await Self.fetch(url, using: transport)
        }
    }

    /// The bytes at `url`, if they are an image.
    @concurrent
    static func fetch(_ url: URL, using transport: Transport) async -> CommonsAnswer<Data> {
        guard let (data, statusCode) = try? await transport(CommonsPhotoQuery.download(url)),
              let body = try? CommonsPhotoQuery.body(of: data, statusCode: statusCode),
              ImageDataFormat.detect(in: body) != nil
        else { return .unanswered }
        return .found(body)
    }
}

// MARK: - For this launch

extension CommonsPhotoRefetch {
    /// Commons, or `nil` for a launch under test, UI tests included.
    static func forThisLaunch() -> CommonsPhotoRefetch? {
        guard !AppLaunchEnvironment.isRunningTests else { return nil }
        return CommonsPhotoRefetch()
    }
}
