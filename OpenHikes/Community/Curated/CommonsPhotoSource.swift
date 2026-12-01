//
//  CommonsPhotoSource.swift
//  OpenHikes
//
//  Wikimedia Commons, asked for the photographs taken along a curated route,
//  or along a hike of the hiker's own that has none.
//
//  ## Asked on open, never for a list
//
//  The rule the route's heights and its surface analysis already follow, and
//  for the same reason: a nearby search offers twenty-five routes and a hiker
//  opens one. So nothing here runs until a curated hike's preview has its
//  route, and the answer goes with the screen — see
//  ``CommunityHikeView/loadCommonsPhotos(along:)``. A hiker who saves the
//  trail keeps copies, credited, under the licences they came with. A hike
//  in the library with no photographs asks the same question the first time
//  its screen is opened, once, and keeps what it finds — see
//  ``HikeCommonsPhotos``.
//
//  ## One question at a time
//
//  The geosearches go out one after another rather than together. Wikimedia's
//  robot policy asks for one request in flight to the Action API, and a busy
//  answer — which the geosearch gives about one time in ten even at one a
//  second — is asked once more after a pause rather than hammered. A stretch
//  that still cannot be asked costs its own photographs and nothing else; the
//  rest of the route is shown. The thumbnails are the exception, and only
//  because the rule is the API's: they come from Wikimedia's image servers, a
//  few at a time — see ``WikimediaCommonsSource/parallelDownloads``.
//
//  ## What is sent
//
//  The middle and the radius of each stretch of the route, a list of page
//  ids, and the app's User-Agent. Never who the hiker is. For a public
//  OpenStreetMap route, not where they are either: a route in Bavaria is
//  asked about identically from Munich and from Sydney. A hike of their own
//  is different, because its line is where they walked, or mean to, and the
//  privacy policy says so. Over Low Data Mode nothing is sent at all — a
//  dozen photographs are megabytes a hiker who turned that on did not ask to
//  spend — and the screen goes without them, as it does for any failure here.
//

import Foundation
import OpenHikesData
import os

/// Where a curated route's photographs come from.
///
/// A protocol for the reason ``CuratedElevationSourcing`` is one: the
/// conformance below reaches a third-party API, and no suite may.
nonisolated protocol CommonsPhotoSourcing: Sendable {
    /// Openly licensed photographs taken along `route`, downloaded into
    /// `directory` and returned in walking order.
    ///
    /// The caller owns `directory` and is what eventually deletes it. A
    /// cancellation stops the downloads before another file is written into
    /// it, which is the guard the preview's discard depends on.
    ///
    /// None is an answer only when Commons was asked about the whole route
    /// and said so. Finding nothing where it could not be asked throws
    /// ``CommonsRouteFailure/unanswered``, which a hike's screen needs to
    /// tell apart from an answer — see ``HikeCommonsPhotos``.
    @concurrent
    func photos(along route: [RouteCoordinate], downloadingInto directory: URL) async throws -> [CommonsPhoto]

    /// The same photographs, with `progress` told how many were picked and
    /// each one as it lands, so the preview can show them before the last —
    /// see ``CommonsRouteProgress``.
    ///
    /// Each report is awaited before the next is made, and all of them before
    /// this returns, so a caller hears them in order and has heard every one
    /// by the time it holds the answer. The answer is still the authority:
    /// it holds exactly the photographs reported as landed, in their slots'
    /// order.
    @concurrent
    func photos(
        along route: [RouteCoordinate],
        downloadingInto directory: URL,
        progress: @Sendable (CommonsRouteProgress) async -> Void
    ) async throws -> [CommonsPhoto]

    /// Openly licensed photographs whose camera stood inside `area`, leaving
    /// out any whose Commons page is in `shown`, downloaded into `directory`
    /// and returned nearest the middle of the area first.
    ///
    /// The trail maker's *Search this area* — see ``TrailDraftPhotos``. The
    /// caller owns `directory` on the terms the route's question sets.
    @concurrent
    func photos(
        in area: CommunitySearchArea,
        avoiding shown: Set<URL>,
        downloadingInto directory: URL
    ) async throws -> [CommonsPhoto]

    /// `photo` with its thumbnail downloaded again into `directory`, or `nil`
    /// when it has nowhere to be fetched from or did not arrive.
    ///
    /// For a photograph whose copy went with the answer it came in — see
    /// ``CommunityCommonsPhotos/usable(_:)``. Only the picture is fetched:
    /// what Commons says about it was already answered, and is on the value.
    @concurrent
    func download(_ photo: CommonsPhoto, into directory: URL) async throws -> CommonsPhoto?
}

nonisolated extension CommonsPhotoSourcing {
    /// The answer alone, reporting nothing on the way, for a source with
    /// nothing worth reporting: the dormant one, and every suite's stub that
    /// is not about this. The preview then says it is looking until the
    /// answer lands, which is what it said before there were reports.
    @concurrent
    func photos(
        along route: [RouteCoordinate],
        downloadingInto directory: URL,
        progress _: @Sendable (CommonsRouteProgress) async -> Void
    ) async throws -> [CommonsPhoto] {
        try await photos(along: route, downloadingInto: directory)
    }

    /// Nothing, for a source with no address to fetch from: the dormant
    /// one, the seeded one, and every suite's stub that is not about this.
    @concurrent
    func download(_ photo: CommonsPhoto, into directory: URL) async -> CommonsPhoto? {
        nil
    }
}

/// Why a route's question has no answer, as opposed to an answer of none.
///
/// The curated preview treats the two alike: neither draws anything. A hike's
/// screen does not, because an answer of none is written down and never asked
/// again, and a route Commons could not be asked about must be asked again —
/// see ``HikeCommonsPhotos``.
nonisolated enum CommonsRouteFailure: Error, Equatable {
    /// Nothing was found, and a stretch's geosearch or a shortlisted file's
    /// details went unanswered — busy, refused, garbled or unreachable — or
    /// every photograph picked failed to arrive.
    case unanswered
}

/// A source that answers nothing, for every launch that has not opted in.
///
/// What ``MergedCommunityTransport`` holds unless the composition root hands
/// it the real one, so a caller that has not thought about it cannot reach
/// Wikimedia from a suite. See ``OpenHikesModel/makeCommunityTransport(retryDeadline:)``.
nonisolated struct DormantCommonsPhotoSource: CommonsPhotoSourcing {
    @concurrent
    func photos(along route: [RouteCoordinate], downloadingInto directory: URL) async -> [CommonsPhoto] {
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
    /// The seam a suite replaces — the shape ``CuratedTrailSource/Transport``
    /// takes, and for the same reason: nothing here may reach the network
    /// from a test.
    typealias Transport = WikimediaSession.Transport
    /// How a busy answer is waited out, replaced in a suite so the retry costs
    /// no wall-clock time.
    typealias Pause = @Sendable (Duration) async throws -> Void

    /// How long a busy geosearch is left before it is asked once more.
    static let busyRetryDelay = Duration.seconds(2)

    /// How many thumbnails are downloaded at once.
    ///
    /// The one-at-a-time rule is the Action API's; the thumbnails come from
    /// Wikimedia's image servers, which a browser showing a gallery asks in
    /// parallel. One at a time, measured against the live service, kept a
    /// dozen photographs off the screen for seventeen seconds. The preview
    /// draws each as it lands, in walking order — see
    /// ``CommonsPhotoArrivals`` — so the first are up long before the last.
    static let parallelDownloads = 4

    /// How many geosearches in a row may fail to reach Commons at all before
    /// the rest of a route's stretches are not asked.
    ///
    /// Each is `CommonsPhotoQuery`'s fifteen-second timeout, and a route has up
    /// to ``CommonsTrailPhotos/maximumAreas`` of them one after another — four
    /// minutes of a spinner on a weak signal. A route that could not reach
    /// Commons for two stretches in a row will not reach it for the third.
    static let unreachableLimit = 2

    private static let logger = Logger(subsystem: "OpenHikes", category: "Community")

    private let transport: Transport
    private let pause: Pause
    /// What earlier searches learned about each file, or `nil` to keep
    /// nothing — see ``CommonsPhotoStore``.
    private let store: CommonsPhotoStore?
    /// Where each Action API request waits its turn — see
    /// ``CommonsRequestGate``.
    private let gate: CommonsRequestGate

    /// - Parameter store: `nil` keeps nothing, which is what a suite about the
    ///   wire format wants and why it is the default here. The composition
    ///   root hands the live source the one in `Caches` — see
    ///   ``OpenHikesModel/makeTrailPhotoSource()``.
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
    func photos(along route: [RouteCoordinate], downloadingInto directory: URL) async throws -> [CommonsPhoto] {
        try await photos(along: route, downloadingInto: directory) { _ in /* nobody is drawing them early */ }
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
        // Whether Commons answered every stretch's geosearch: what decides
        // whether finding nothing is an answer — see ``CommonsRouteFailure``.
        // Not whether it was reached, which is the breaker's: a busy, refused
        // or garbled answer reached it and answered nothing.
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
        // Twice through the spread, because the metadata decides between the
        // two: the first picks a batch of files standing on the line to ask
        // about, the second picks the ones to show from those that turned out
        // to be photographs under a licence this app can honour.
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
        // Asked about by where the camera stood rather than the pin on the
        // line, which is what ``CommonsPhotoStore`` files a page under.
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
        // Photographs picked and none arrived, or none left to pick from a
        // route or a shortlist not all of which was answered: none is an
        // answer only when everything asked about was.
        if landed.isEmpty, !chosen.isEmpty || !everyStretchAnswered || !described.isComplete {
            throw CommonsRouteFailure.unanswered
        }
        return landed
    }

    /// One geosearch over the area rather than one per stretch, because the
    /// area *is* one piece of map — the one a pill was tapped over, asked
    /// about as the circle through the corners of the map on screen, and
    /// never wider than ``CommonsTrailPhotos/maximumRadiusMeters``. Then the
    /// same two steps the route takes, kept to the map on screen and spread
    /// over a grid rather than along a line — see ``CommonsAreaPhotos``.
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
        // What is already on the map is left out after the metadata rather
        // than before it: the page is what names a photograph, and the
        // geosearch knows only page ids. So a second tap over the same valley
        // offers the next photographs along rather than the same ones again.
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
              // A name of its own rather than the page's, so a copy fetched
              // again never lands on a file a search may still be reading.
              let url = try await fetch(thumbnail, into: directory, named: "commons-\(UUID().uuidString).jpeg")
        else { return nil }
        var again = photo
        again.fileURL = url
        return again
    }
}

// MARK: - The three steps

nonisolated private extension WikimediaCommonsSource {
    /// The files whose camera stood inside `area`.
    ///
    /// When the geosearch cannot be asked — busy twice, refused, offline —
    /// these are the files earlier searches on this device found there, which
    /// may be none. The failure is logged and the rest of the route goes on.
    /// See ``CommonsPhotoStore`` for why a partial answer beats none here.
    ///
    /// `reachedCommons` is `false` only when the request itself failed — a
    /// timeout, no route — and not for a busy or refused answer, which came
    /// from Commons. `answered` is `true` only when the geosearch itself
    /// answered: the files are what Commons has there, not what was kept.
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
                \(error.localizedDescription, privacy: .public)
                """
            )
            return (known.map(\.candidate), !(error is URLError), false)
        }
    }

    /// What Commons says about each of `candidates` that this app may show,
    /// keyed by page id.
    ///
    /// Only the pages ``CommonsPhotoStore`` has no answer for are asked
    /// about, and their answers are written down — the ones this app may not
    /// show as well, but only the ones Commons actually answered about; see
    /// ``CommonsImageInfo``. A request that fails costs the unknown pages and keeps
    /// the known ones; it is thrown only when nothing was known, which is how
    /// it behaved before anything was kept.
    ///
    /// `isComplete` says whether every page has an answer, kept or fresh: a
    /// page answered with a `thumberror`, or one the answer was silent
    /// about, has none, and a route whose only candidates were such pages
    /// has not been answered — see ``CommonsRouteFailure``.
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
                "Commons file details failed, showing known files: \(error.localizedDescription, privacy: .public)"
            )
            return (known, false)
        }
        let answered = Dictionary(fetched.files.map { ($0.pageID, $0) }) { first, _ in first }
        // Only the pages the answer spoke about. One past the batch
        // `imageInfo(of:)` sends was never asked, and one the answer is
        // silent about was asked and not answered — neither is a *no*.
        let spoken = unknown.filter { fetched.answered.contains($0.pageID) }
        store?.save(spoken.map { CommonsPage($0, file: answered[$0.pageID]) })
        return (known.merging(answered) { first, _ in first }, spoken.count == unknown.count)
    }

    /// Each of `chosen`'s thumbnails, written into `directory`, in the order
    /// `chosen` gave them.
    ///
    /// ``WikimediaCommonsSource/parallelDownloads`` at a time, and one failure
    /// at a time: a thumbnail that does not arrive, or arrives as something
    /// other than an image, costs itself.
    ///
    /// `progress` hears how many there are before the first is asked for,
    /// and each one as it finishes, by its place in `chosen` — see
    /// ``CommonsRouteProgress``. Only the route's question listens; an area's
    /// photographs go onto the map together.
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
                // The next download goes out before the report, so the
                // preview's turn to draw never holds a slot empty.
                if let (index, (spot, file)) = queued.next() {
                    group.addTask { (index, try await photo(spot, described: file, into: directory)) }
                }
                await progress(.landed(slot: finished, photo: arrived))
            }
            return work.indices.compactMap { landed[$0] }
        }
    }

    /// One thumbnail, written into `directory` and pinned at `spot` — or `nil`
    /// when it did not arrive as an image or could not be written.
    ///
    /// Throws only a cancellation, and checks for one before the write: the
    /// check ``CloudKitCommunityTransport`` makes before its own copies, so a
    /// hiker who backed out has nothing written into a directory their screen
    /// has already deleted.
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

    /// A thumbnail written into `directory` as `name` — or `nil` when it did
    /// not arrive as an image or could not be written. Throws only a
    /// cancellation, for the reason ``photo(_:described:into:)`` gives.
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
    /// Each try waits its turn at the gate, and the pause between them holds
    /// nobody else up.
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
