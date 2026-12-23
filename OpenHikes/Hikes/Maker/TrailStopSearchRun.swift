//
//  TrailStopSearchRun.swift
//  OpenHikes
//
//  What the stop search *does*: which row it was opened from, the place a
//  pick resolves to, and the one `MKLocalSearch` a tapped suggestion runs.
//  `TrailStopSearch.swift` is the sheet.
//
//  A file of its own so that the coverage floor measures it: the sheet is on
//  `Scripts/coverage-exclusions.txt`.
//

import CoreLocation
import MapKit
import Observation

/// Which row a search was started from, and therefore what picking a result
/// does.
nonisolated enum TrailStopSearchTarget: Equatable, Sendable {
    /// Replace the place this point stands for, keeping its place in the line.
    case existing(id: UUID, role: TrailStopRole)
    /// Put a new stop on the end.
    case newStop
    /// Fill the open start or destination field.
    case open(TrailStopRole)

    /// What the sheet is called while it is up: the row's own word, so that a
    /// hiker sees which row they opened.
    var title: String {
        switch self {
        case .existing(_, let role), .open(let role): role.title
        case .newStop: String(localized: "Add Stop")
        }
    }

    /// Whether the place picked here ends up as the start or the destination,
    /// which decides where the camera goes: an end frames the whole line, and a
    /// stop in the middle is shown itself.
    ///
    /// *Add Stop* is an end too: it fills an open field or appends a new
    /// destination (``TrailDraftController/appendWaypoint(at:named:)``).
    var landsOnAnEnd: Bool {
        switch self {
        case .existing(_, .stop): false
        case .existing, .open, .newStop: true
        }
    }
}

/// A place the sheet is about to hand back. An empty name is for
/// ``TrailStopNamer`` to fill.
nonisolated struct TrailStopSearchPick: Equatable, Sendable {
    var name: String
    /// The address line the suggestion carried, which a recent entry shows. May
    /// be empty.
    var subtitle: String = ""
    var latitude: Double
    var longitude: Double

    var clCoordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    /// The first result of a response, or `nil` for one with nothing in it or
    /// nothing at a valid coordinate.
    init?(firstOf items: [MKMapItem], fallbackName: String, subtitle: String = "") {
        guard let item = items.first else { return nil }
        let coordinate = item.standingLocation.coordinate
        guard CLLocationCoordinate2DIsValid(coordinate) else { return nil }
        // MapKit's own spelling before the completion's title: "kehlstein"
        // comes back as "Kehlsteinhaus".
        name = TrailStopName.chosen(item) ?? fallbackName
        self.subtitle = subtitle
        latitude = coordinate.latitude
        longitude = coordinate.longitude
    }

    init(name: String, coordinate: CLLocationCoordinate2D, subtitle: String = "") {
        self.name = name
        self.subtitle = subtitle
        latitude = coordinate.latitude
        longitude = coordinate.longitude
    }
}

/// What the sheet is doing, for as long as it is up. Held by
/// ``TrailDraftView``, so that it outlives the sheet: a hiker who taps a row
/// and swipes the sheet away wants no stop, and `target` going `nil` says so.
@MainActor
@Observable
final class TrailStopSearchRun {
    /// Which row this is about, or `nil` when the sheet is not up.
    private(set) var target: TrailStopSearchTarget?

    /// What the field opens holding: the name of the stop already in the row,
    /// or nothing.
    private(set) var prefill = ""

    /// The completion currently being resolved, so its row can say so.
    private(set) var resolving: MKLocalSearchCompletion?

    /// Whether the last resolve found nothing. Cleared by the next keystroke.
    private(set) var didFail = false

    @ObservationIgnored private var task: Task<Void, Never>?

    /// Makes the search a tapped suggestion runs. A suite passes its own,
    /// because it may not reach MapKit.
    @ObservationIgnored private let makeSearch: (MKLocalSearch.Request) -> any LocalSearching

    init(makeSearch: @escaping (MKLocalSearch.Request) -> any LocalSearching = { MKLocalSearch(request: $0) }) {
        self.makeSearch = makeSearch
    }

    /// Points the sheet at a row, with what its field opens holding.
    func begin(_ target: TrailStopSearchTarget, prefill: String = "") {
        cancel()
        self.target = target
        self.prefill = prefill
    }

    /// The sheet has gone. Whatever it had in flight goes with it.
    func end() {
        cancel()
        target = nil
    }

    func cancel() {
        task?.cancel()
        task = nil
        if resolving != nil { resolving = nil }
        if didFail { didFail = false }
    }

    /// Runs one `MKLocalSearch` for a tapped completion and hands the answer to
    /// `deliver`. Near the region the suggestions were for, or the two halves
    /// of one list answer at two scales.
    func resolve(
        _ completion: MKLocalSearchCompletion,
        near region: MKCoordinateRegion?,
        deliver: @escaping (TrailStopSearchPick) -> Void
    ) {
        cancel()
        resolving = completion
        let request = MKLocalSearch.Request(completion: completion)
        if let region {
            request.region = region
            request.regionPriority = .default
        }
        let search = makeSearch(request)
        task = Task { [weak self] in
            // Cancelling this task cancels MapKit's request too.
            let response = try? await search.startCancellingWithTask()
            guard let self, !Task.isCancelled else { return }
            resolving = nil
            guard let response,
                  let pick = TrailStopSearchPick(
                      firstOf: response.mapItems,
                      fallbackName: completion.title,
                      subtitle: completion.subtitle
                  )
            else {
                // Said, because the hiker is waiting for the row they tapped to
                // do something.
                didFail = true
                return
            }
            deliver(pick)
        }
    }
}
