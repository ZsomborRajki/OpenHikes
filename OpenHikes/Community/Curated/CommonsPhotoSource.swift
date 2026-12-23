//
//  CommonsPhotoSource.swift
//  OpenHikes
//
//  Wikimedia Commons, asked for the photographs taken along a route or inside
//  an area.
//
//  **Asked when a route is opened, never for a list**: a search offers a page
//  of routes and a hiker opens one. A curated route asks as its preview lands,
//  and a library hike with no photographs once, the first time it is opened
//  (``HikeCommonsPhotos``).
//
//  **One question at a time.** Wikimedia's robot policy asks for one request in
//  flight to the Action API, so each goes through ``CommonsRequestGate``, and a
//  busy answer is asked once more after a pause. The thumbnails come from
//  Wikimedia's image servers, a few at a time
//  (``WikimediaCommonsSource/parallelDownloads``).
//
//  What is sent is the middle and radius of each stretch, page ids and the
//  app's User-Agent, never who the hiker is. A hike of their own does say where
//  they walked, and the privacy policy says so. Over Low Data Mode nothing is
//  sent.
//

import Foundation
import OpenHikesData
import os

/// Where a curated route's photographs come from. A protocol, because the
/// conformance below reaches a third-party API and no suite may.
nonisolated protocol CommonsPhotoSourcing: Sendable {
    /// Openly licensed photographs taken along `route`, downloaded into
    /// `directory` and returned in walking order.
    ///
    /// The caller owns `directory` and deletes it. A cancellation stops the
    /// downloads before another file is written into it.
    ///
    /// Throws ``CommonsRouteFailure/unanswered`` for finding nothing where
    /// Commons could not be asked about the whole route. So an empty answer
    /// means there are none.
    ///
    /// `progress` hears how many were picked and each one as it lands, in
    /// order, and all of it before this returns.
    @concurrent
    func photos(
        along route: [RouteCoordinate],
        downloadingInto directory: URL,
        progress: @Sendable (CommonsRouteProgress) async -> Void
    ) async throws -> [CommonsPhoto]

    /// Openly licensed photographs whose camera stood inside `area`, leaving
    /// out any whose Commons page is in `shown`, downloaded into `directory`,
    /// which the caller owns, and returned nearest the middle of the area
    /// first.
    @concurrent
    func photos(
        in area: CommunitySearchArea,
        avoiding shown: Set<URL>,
        downloadingInto directory: URL
    ) async throws -> [CommonsPhoto]

    /// `photo` with its thumbnail downloaded again into `directory`, or `nil`
    /// when it has nowhere to be fetched from or did not arrive. For a
    /// photograph whose copy went with the answer it came in.
    @concurrent
    func download(_ photo: CommonsPhoto, into directory: URL) async throws -> CommonsPhoto?
}

nonisolated extension CommonsPhotoSourcing {
    /// Nothing, for a source with no address to fetch from.
    @concurrent
    func download(_ photo: CommonsPhoto, into directory: URL) async -> CommonsPhoto? {
        nil
    }
}

/// Why a route's question has no answer, as opposed to an answer of none, which
/// a hike's screen writes down and never asks about again: see
/// ``HikeCommonsPhotos``.
nonisolated enum CommonsRouteFailure: Error, Equatable {
    /// Nothing was found, and a stretch's geosearch or a file's details went
    /// unanswered, or every photograph picked failed to arrive.
    case unanswered
}

/// A source that answers nothing, for every launch that has not opted in, so
/// that a caller which has not thought about it cannot reach Wikimedia from a
/// suite.
nonisolated struct DormantCommonsPhotoSource: CommonsPhotoSourcing {
    @concurrent
    func photos(
        along route: [RouteCoordinate],
        downloadingInto directory: URL,
        progress _: @Sendable (CommonsRouteProgress) async -> Void
    ) async -> [CommonsPhoto] {
        []
    }

    @concurrent
    func photos(
        in area: CommunitySearchArea,
        avoiding shown: Set<URL>,
        downloadingInto directory: URL
    ) async -> [CommonsPhoto] {
        []
    }
}

/// Wikimedia Commons, through its public API.
nonisolated struct WikimediaCommonsSource: CommonsPhotoSourcing {
    /// The seam a suite replaces.
    typealias Transport = WikimediaSession.Transport
    /// How a busy answer is waited out, replaced in a suite so the retry costs
    /// no time.
    typealias Pause = @Sendable (Duration) async throws -> Void

    /// How long a busy geosearch is left before it is asked once more.
    static let busyRetryDelay = Duration.seconds(2)

    /// How many thumbnails are downloaded at once. One at a time kept a dozen
    /// photographs off the screen for seventeen seconds, measured against the
    /// live service.
    static let parallelDownloads = 4

    /// How many geosearches in a row may fail to reach Commons before the rest
    /// of a route's stretches are not asked. Each can take its whole
    /// fifteen-second timeout, and a route has up to
    /// ``CommonsTrailPhotos/maximumAreas``: four minutes on a weak signal.
    static let unreachableLimit = 2

    private static let logger = Logger(subsystem: "OpenHikes", category: "Community")

    private let transport: Transport
    private let pause: Pause
    /// What earlier searches learned about each file, or `nil` to keep nothing.
    private let store: CommonsPhotoStore?
    private let gate: CommonsRequestGate

    /// - Parameter store: `nil` keeps nothing, which is what a suite about the
    ///   wire format wants.
    /// - Parameter gate: The app's own when `nil` and the source reaches the
    ///   network, and one of its own for a suite's transport.
    init(
        transport: Transport? = nil,
        pause: Pause? = nil,
        store: CommonsPhotoStore? = nil,
        gate: CommonsRequestGate? = nil
    ) {
        self.gate = gate ?? .forSource(reachingNetwork: transport == nil)
        self.transport = transport ?? WikimediaSession.transport
        self.pause = pause ?? { try await Task.sleep(for: $0) }
        self.store = store
    }

    @concurrent
    func photos(
        along route: [RouteCoordinate],
        downloadingInto directory: URL,
        progress: @Sendable (CommonsRouteProgress) async -> Void
    ) async throws -> [CommonsPhoto] {
        guard route.count > 1 else { return [] }
        let profile = RouteProfile(route: route)
        var found: [CommonsPhotoCandidate] = []
        var unreachable = 0
        // Whether finding nothing is an answer. Not the same as whether Commons
        // was reached: a busy or refused answer reached it and answered
        // nothing.
        var everyStretchAnswered = true
        for area in CommonsTrailPhotos.areas(along: route) {
            try Task.checkCancellation()
            let search = try await candidates(around: area)
            found += search.files
            if !search.answered { everyStretchAnswered = false }
            unreachable = search.reachedCommons ? 0 : unreachable + 1
            if unreachable >= Self.unreachableLimit {
                Self.logger.info("Commons is unreachable, the remaining stretches are not asked")
                break
            }
        }
        let length = profile.totalDistanceMeters
        // Spread twice: first over the files standing on the line, to pick
        // which to ask about, then over those that turned out to be showable.
        let shortlist = CommonsTrailPhotos.spread(
            CommonsTrailPhotos.placed(found, on: profile),
            limit: CommonsPhotoQuery.imageInfoBatch,
            over: length
        )
        guard !shortlist.isEmpty else {
            guard everyStretchAnswered else { throw CommonsRouteFailure.unanswered }
            return []
        }
        try Task.checkCancellation()
        // By where the camera stood rather than the pin on the line, which is
        // what ``CommonsPhotoStore`` files a page under.
        let cameras = Dictionary(found.map { ($0.pageID, $0) }) { first, _ in first }
        let described = try await files(for: shortlist.compactMap { cameras[$0.pageID] })
        let files = described.files
        let chosen = CommonsTrailPhotos.chosen(
            shortlist.filter { files[$0.pageID] != nil },
            authors: files.compactMapValues(\.credit.author),
            limit: CommonsTrailPhotos.photoLimit,
            over: length
        )
        let landed = try await download(chosen.map(\.spot), described: files, into: directory, progress: progress)
        if landed.isEmpty, !chosen.isEmpty || !everyStretchAnswered || !described.isComplete {
            throw CommonsRouteFailure.unanswered
        }
        return landed
    }

    /// One geosearch, because the area is one piece of map. See
    /// ``CommonsAreaPhotos``.
    @concurrent
    func photos(
        in area: CommunitySearchArea,
        avoiding shown: Set<URL>,
        downloadingInto directory: URL
    ) async throws -> [CommonsPhoto] {
        let asked = CommonsAreaPhotos.asked(area)
        let found = try await candidates(around: asked).files
        let shortlist = CommonsAreaPhotos.spread(found, in: asked, limit: CommonsPhotoQuery.imageInfoBatch)
        guard !shortlist.isEmpty else { return [] }
        try Task.checkCancellation()
        // After the metadata, because a photograph is named by its page and the
        // geosearch knows only page ids. So a second tap over the same valley
        // offers the next ones along.
        let files = try await files(for: shortlist).files
            .filter { !shown.contains($0.value.credit.license.sourceURL) }
        let chosen = CommonsAreaPhotos.chosen(
            shortlist.filter { files[$0.pageID] != nil },
            authors: files.compactMapValues(\.credit.author),
            limit: CommonsAreaPhotos.photoLimit,
            in: asked
        )
        return try await download(chosen, described: files, into: directory)
    }

    @concurrent
    func download(_ photo: CommonsPhoto, into directory: URL) async throws -> CommonsPhoto? {
        guard let thumbnail = photo.thumbnailURL,
              // A name of its own, so that a copy fetched again never lands on
              // a file a search may still be reading.
              let url = try await fetch(thumbnail, into: directory, named: "commons-\(UUID().uuidString).jpeg")
        else { return nil }
        var again = photo
        again.fileURL = url
        return again
    }
}

// MARK: - The three steps

nonisolated private extension WikimediaCommonsSource {
    /// The files whose camera stood inside `area`, or, when the geosearch
    /// cannot be asked, those earlier searches on this device found there.
    ///
    /// `reachedCommons` is `false` only when the request itself failed: a busy
    /// or refused answer came from Commons. `answered` is `true` only when the
    /// geosearch answered.
    func candidates(
        around area: CommunitySearchArea
    ) async throws -> (files: [CommonsPhotoCandidate], reachedCommons: Bool, answered: Bool) {
        do {
            let files = try await answer(CommonsPhotoQuery.geosearch(around: area)) { data in
                try CommonsPhotoQuery.candidates(from: data)
            }
            return (files, true, true)
        } catch let error where !RequestCancellation.covers(error) {
            let known = store?.pages(near: area, limit: CommonsPhotoQuery.geosearchLimit) ?? []
            Self.logger.info(
                """
                A Commons geosearch failed, \(known.count) files known from before: \
                \(error.publicLogText, privacy: .public)
                """
            )
            return (known.map(\.candidate), !(error is URLError), false)
        }
    }

    /// What Commons says about each of `candidates` that this app may show,
    /// keyed by page id. Only the pages ``CommonsPhotoStore`` has no answer for
    /// are asked about, and a request that fails is thrown only when nothing
    /// was known.
    ///
    /// `isComplete` says whether every page has an answer, kept or fresh.
    func files(
        for candidates: [CommonsPhotoCandidate]
    ) async throws -> (files: [Int: CommonsFile], isComplete: Bool) {
        var known: [Int: CommonsFile] = [:]
        var unknown: [CommonsPhotoCandidate] = []
        for candidate in candidates {
            if let page = store?.page(candidate.pageID) {
                known[candidate.pageID] = page.file
            } else {
                unknown.append(candidate)
            }
        }
        guard !unknown.isEmpty else { return (known, true) }
        let fetched: CommonsImageInfo
        do {
            fetched = try await answer(CommonsPhotoQuery.imageInfo(of: unknown.map(\.pageID))) { data in
                try CommonsPhotoQuery.imageInfo(from: data)
            }
        } catch let error where !RequestCancellation.covers(error) && !known.isEmpty {
            Self.logger.info(
                "Commons file details failed, showing known files: \(error.publicLogText, privacy: .public)"
            )
            return (known, false)
        }
        let answered = Dictionary(fetched.files.map { ($0.pageID, $0) }) { first, _ in first }
        // Only the pages the answer spoke about: a page it is silent about was
        // not told *no*. See ``CommonsImageInfo``.
        let spoken = unknown.filter { fetched.answered.contains($0.pageID) }
        store?.save(spoken.map { CommonsPage($0, file: answered[$0.pageID]) })
        return (known.merging(answered) { first, _ in first }, spoken.count == unknown.count)
    }

    /// Each of `chosen`'s thumbnails, written into `directory`, in the order
    /// `chosen` gave them. One that does not arrive, or is no image, costs
    /// itself alone.
    ///
    /// `progress` hears how many there are before the first is asked for, and
    /// each one as it finishes, by its place in `chosen`.
    func download(
        _ chosen: [CommonsPhotoCandidate],
        described files: [Int: CommonsFile],
        into directory: URL,
        progress: @Sendable (CommonsRouteProgress) async -> Void = { _ in /* nobody is listening */ }
    ) async throws -> [CommonsPhoto] {
        let work = chosen.compactMap { spot in files[spot.pageID].map { (spot, $0) } }
        await progress(.picked(work.count))
        return try await withThrowingTaskGroup(of: (Int, CommonsPhoto?).self) { group in
            var queued = work.enumerated().makeIterator()
            var landed: [Int: CommonsPhoto] = [:]
            for _ in 0..<Self.parallelDownloads {
                guard let (index, (spot, file)) = queued.next() else { break }
                group.addTask { (index, try await photo(spot, described: file, into: directory)) }
            }
            while let (finished, arrived) = try await group.next() {
                landed[finished] = arrived
                // Before the report, so that the preview's turn to draw never
                // holds a slot empty.
                if let (index, (spot, file)) = queued.next() {
                    group.addTask { (index, try await photo(spot, described: file, into: directory)) }
                }
                await progress(.landed(slot: finished, photo: arrived))
            }
            return work.indices.compactMap { landed[$0] }
        }
    }

    /// One thumbnail, written into `directory` and pinned at `spot`, or `nil`
    /// when it did not arrive as an image or could not be written.
    func photo(
        _ spot: CommonsPhotoCandidate,
        described file: CommonsFile,
        into directory: URL
    ) async throws -> CommonsPhoto? {
        guard let url = try await fetch(file.thumbnailURL, into: directory, named: "commons-\(spot.pageID).jpeg")
        else { return nil }
        return CommonsPhoto(
            pin: CommunityPhotoPin(capturedAt: file.capturedAt, coordinate: spot.coordinate),
            fileURL: url,
            credit: file.credit,
            thumbnailURL: file.thumbnailURL
        )
    }

    /// A thumbnail written into `directory` as `name`, or `nil`. Throws only a
    /// cancellation, and checks for one before the write, because a screen that
    /// has gone has already deleted the directory.
    func fetch(_ thumbnail: URL, into directory: URL, named name: String) async throws -> URL? {
        try Task.checkCancellation()
        guard let data = try? await once(CommonsPhotoQuery.download(thumbnail), reading: { $0 }),
              ImageDataFormat.detect(in: data) != nil
        else { return nil }
        try Task.checkCancellation()
        let url = directory.appendingPathComponent(name, isDirectory: false)
        guard (try? Self.write(data, to: url)) != nil else { return nil }
        return url
    }

    /// One Action API request read by `read`, asked once more after
    /// ``WikimediaCommonsSource/busyRetryDelay`` when the answer was *busy*.
    /// The pause between the two is outside the gate, so it holds nobody else
    /// up.
    func answer<Answer>(_ request: URLRequest, reading read: (Data) throws -> Answer) async throws -> Answer {
        do {
            return try await gate.run { try await once(request, reading: read) }
        } catch CommonsPhotoFailure.busy {
            try await pause(Self.busyRetryDelay)
            return try await gate.run { try await once(request, reading: read) }
        }
    }

    func once<Answer>(_ request: URLRequest, reading read: (Data) throws -> Answer) async throws -> Answer {
        let (data, statusCode) = try await transport(request)
        return try read(CommonsPhotoQuery.body(of: data, statusCode: statusCode))
    }

    static func write(_ data: Data, to url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try data.write(to: url, options: .atomic)
    }
}
