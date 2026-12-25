//
//  CommunityTitleSearch.swift
//  OpenHikes
//
//  The hikes and routes found by the name typed in the map's search field. It
//  works with the *Community* tab away, and has rows and a request of its own:
//  nothing the map or the tab does touches either.
//
//  ``CommunityBrowser`` holds the one there is, and tells it where the map is.
//

import Foundation
import MapKit
import Observation
import os

/// What was asked: the normalized words, and the area their routes from
/// OpenStreetMap were looked for in. Two are the same question only when both
/// agree.
nonisolated private struct CommunityTitleRequest: Equatable, Sendable {
    var title: String
    var area: CommunitySearchArea?
}

@MainActor
@Observable
final class CommunityTitleSearch {
    private static let logger = Logger(subsystem: "OpenHikes", category: "Community")
    private static let quietPeriodMilliseconds = 300
    private static let quietPeriod: Duration = .milliseconds(quietPeriodMilliseconds)

    /// What the search results draw, with blocked authors taken out.
    var matchingListings: [CommunityListing] { blockList.excludingBlocked(results) }

    /// The answer as it came back, blocked authors included.
    private var results: [CommunityListing] = []

    /// Where the map last came to rest, or `nil` before it has. Written on
    /// every pan, so nothing that draws may depend on it.
    @ObservationIgnored var region: MKCoordinateRegion?
    @ObservationIgnored private let transport: (any CommunityTransporting)?
    @ObservationIgnored private let blockList: CommunityBlockList
    @ObservationIgnored private var task: Task<Void, Never>?
    /// The normalized words in the field. Changed only by
    /// ``prepare(matching:)``, which clears ``requested`` with it.
    @ObservationIgnored private var title = ""
    /// What was last asked. Asking it again reuses the answer. `nil` once the
    /// answer failed or missed a square, so that the field can ask the same
    /// again.
    @ObservationIgnored private var requested: CommunityTitleRequest?

    /// Requests that have not landed yet. What a suite waits on.
    @ObservationIgnored private(set) var requestsInFlight = 0

    /// - Parameter transport: `nil` for a launch that must not reach CloudKit,
    ///   which asks nothing.
    init(transport: (any CommunityTransporting)?, blockList: CommunityBlockList) {
        self.transport = transport
        self.blockList = blockList
    }

    static func normalized(_ query: String) -> String {
        query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// Invalidates an old response at once, before the quiet period. The field
    /// calls this on every edit, an empty one included, so that clearing never
    /// waits for the replacement task to start.
    func prepare(matching query: String) {
        let normalized = Self.normalized(query)
        guard normalized != title else { return }
        title = normalized
        requested = nil
        task?.cancel()
        task = nil
        // They answered the *previous* words.
        results = []
    }

    /// Owned by the search field's `.task(id:)`: another edit, or the field
    /// going away, cancels the wait. Return calls ``search(matching:)``
    /// directly.
    func searchAfterQuietPeriod(
        matching query: String,
        clock: some Clock<Duration> = ContinuousClock()
    ) async {
        guard !Task.isCancelled, transport != nil else { return }
        prepare(matching: query)
        let normalized = Self.normalized(query)
        guard !normalized.isEmpty, requested != currentRequest else { return }
        do {
            try await clock.sleep(for: Self.quietPeriod)
        } catch { return }
        guard !Task.isCancelled, title == normalized else { return }
        search(matching: query)
    }

    /// Asks for titles that match, at once. A quiet period that expires later
    /// makes no second request.
    ///
    /// The same words over the same area reuse the answer, so the sheet can
    /// call this as the field comes back into focus. Over another area they are
    /// another search, because the routes are looked for around the map.
    func search(matching query: String) {
        prepare(matching: query)
        let request = currentRequest
        guard let transport, !request.title.isEmpty, requested != request else { return }
        requested = request
        let words = query.trimmingCharacters(in: .whitespacesAndNewlines)
        // Read as it is asked. A block made while it is out is applied when the
        // rows are read.
        let excluded = blockList.blockedIDs
        let previous = task
        previous?.cancel()
        requestsInFlight += 1
        task = Task { [weak self] in
            // Runs on every exit, superseded and cancelled ones included.
            defer { self?.requestsInFlight -= 1 }
            // Cancelling a task does not stop it, so two would be out at once.
            await previous?.value
            guard !Task.isCancelled else { return }
            do {
                let answer = try await transport.listings(
                    matching: words,
                    near: request.area,
                    limit: CommunityQueryPolicy.resultLimit,
                    excluding: excluded,
                    firstHalf: { [weak self] rows in await self?.acceptFirstHalf(rows, answering: request) }
                )
                self?.accept(answer, answering: request)
            } catch let error where RequestCancellation.covers(error) {
                return
            } catch {
                guard !Task.isCancelled else { return }
                let failure = CommunityFailure(error)
                Self.logger.error(
                    "Community title search failed: \(failure.localizedDescription, privacy: .public)"
                )
                // Nothing on screen says so. Forgetting that the words were
                // asked is what lets Return ask them again.
                self?.requested = nil
            }
        }
    }

    /// Takes out a hike that is no longer in the database: see
    /// ``CommunityBrowser/forgetTakenDown(_:)``.
    func forgetTakenDown(_ listing: CommunityListing) {
        results.removeAll { $0.id == listing.id }
    }
}

private extension CommunityTitleSearch {
    /// What the words in the field would ask now: around where the map is, by
    /// ``CommunityQueryPolicy/titleSearchArea(for:)``.
    var currentRequest: CommunityTitleRequest {
        CommunityTitleRequest(title: title, area: region.map(CommunityQueryPolicy.titleSearchArea(for:)))
    }

    /// Whether an answer to `request` is still wanted: it was not superseded,
    /// and the words were not edited since.
    func isAwaiting(_ request: CommunityTitleRequest) -> Bool {
        !Task.isCancelled && request == requested
    }

    /// Draws the half of an answer that landed first, while the other is still
    /// on its way.
    func acceptFirstHalf(_ rows: [CommunityListing], answering request: CommunityTitleRequest) {
        guard isAwaiting(request) else { return }
        results = rows
    }

    func accept(_ answer: CommunityNearbyAnswer, answering request: CommunityTitleRequest) {
        guard isAwaiting(request) else { return }
        results = answer.listings
        // An answer that missed a square is not one to reuse: the same text may
        // ask again, and find what that square holds.
        if case .incomplete = answer.curatedNotice { requested = nil }
    }
}
