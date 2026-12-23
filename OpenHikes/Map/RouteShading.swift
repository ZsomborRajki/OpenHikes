//
//  RouteShading.swift
//  OpenHikes
//
//  The selected hike's line, colored stretch by stretch on the ``RouteShade``
//  scale: by OpenStreetMap's SAC grade for the way beneath it, by how steep the
//  ground is, or not at all, as *Color By* in Route Style says
//  (``RouteColoring``).
//
//  Neither answer is stored: a column of stretches would be a copy of the
//  route, for something the trail graph answers in milliseconds once it is
//  cached. The Difficulty section's figures are stored once, though
//  (`Hike.surfaceMetersByCategory`), so newer tagging can set the bar and the
//  line apart. Both come from ``TrailBreakdownAnalyzer``.
//
//  Held in a reference type the map alone observes, because no SwiftUI view
//  has to run again for it.
//

import CoreLocation
import Foundation
import Observation
import OpenHikesData

/// What the selected hike's line is colored by. One setting for every hike,
/// because it is a way of reading the map and not of styling a route.
nonisolated enum RouteColoring: String, CaseIterable, Sendable {
    case difficulty = "difficulty"
    /// How steep each stretch is, from the route's own heights.
    case elevation = "elevation"
    /// The hike's own color, everywhere: *None* on the control.
    case off = "off"

    /// What the line is colored by until the hiker chooses. Elevation, because it
    /// is measured from the route alone, offline and at once, where a grade needs
    /// a tagged way and a downloaded trail graph.
    static let initial = Self.elevation
}

@Observable
final class RouteShading {
    /// Nonisolated for the reason ``LocationManager``'s is.
    nonisolated deinit { /* intentionally empty */ }

    /// One colored stretch of the line, built off the main actor.
    nonisolated struct Stretch: Sendable {
        let shade: RouteShade
        let coordinates: [CLLocationCoordinate2D]
        /// The stretch as distances along the line, for the elevation graph.
        let meters: ClosedRange<Double>
    }

    /// Bumped on every change to what the map should draw, and what the
    /// coordinator observes: see ``WalkHighlight/revision``.
    private(set) var revision = 0
    /// Which hike ``stretches`` were measured along. The map draws them only over
    /// that hike's line.
    @ObservationIgnored private(set) var hikeID: UUID?
    /// The colored stretches, in route order. Empty where there is nothing to
    /// color on, and until the answer lands.
    @ObservationIgnored private(set) var stretches: [Stretch] = []

    /// The *Color By* control. Observed for that control; the map reads only
    /// ``stretches``.
    private(set) var coloring: RouteColoring

    /// The measurement in flight, if any. Readable so a suite can wait on the
    /// effect.
    @ObservationIgnored private(set) var measurement: Task<Void, Never>?

    @ObservationIgnored private let provider: (any TrailGraphProviding)?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let lines: SelectedLine
    @ObservationIgnored private var followed: Hike?
    /// Identifies the current measurement, so a replaced one that already has its
    /// answer drops it.
    @ObservationIgnored private var generation = 0

    /// Raised by the first write to the followed hike's line after it was last
    /// measured. Synchronously, because the map can draw the new line before a hop
    /// lands, and must not hand it the old one's colors.
    @ObservationIgnored private var lineWrite = SelectedLine.Write()

    /// Whether ``stretches`` were measured along the followed hike's line as it is
    /// now. A line can be replaced under its hike's id, so the map asks this and
    /// does not trust ``hikeID`` alone.
    var describesCurrentLine: Bool { !lineWrite.isRaised }

    /// `provider` is `nil` exactly where ``OpenHikesModel/trailGraphProvider`` is,
    /// and then no grade is ever measured. Steepness needs none.
    init(
        provider: (any TrailGraphProviding)?,
        defaults: UserDefaults = .standard,
        lines: SelectedLine = SelectedLine()
    ) {
        self.provider = provider
        self.defaults = defaults
        self.lines = lines
        coloring = Self.storedColoring(in: defaults)
    }

    /// The remembered position, or `off` where the older on/off switch was turned
    /// off, or the default.
    private static func storedColoring(in defaults: UserDefaults) -> RouteColoring {
        if let stored = defaults.string(forKey: SettingsKey.routeColoring).flatMap(RouteColoring.init(rawValue:)) {
            return stored
        }
        if defaults.object(forKey: SettingsKey.legacyRouteDifficultyColors) as? Bool == false {
            return .off
        }
        return .initial
    }

    /// Measures `hike`'s route, or clears the map with `nil`. Another hike clears
    /// the old one's stretches at once. The same hike again keeps them until the
    /// new answer lands, so the line does not flash back to its plain color.
    func follow(_ hike: Hike?) {
        followed = hike
        if hike?.id != hikeID { publish(hikeID: nil, stretches: []) }
        measure()
    }

    /// Moves the control, remembers it, and clears the line before measuring it
    /// again: the old mode's colors mean something else.
    func setColoring(_ coloring: RouteColoring) {
        guard coloring != self.coloring else { return }
        self.coloring = coloring
        defaults.set(coloring.rawValue, forKey: SettingsKey.routeColoring)
        cancelMeasurement()
        publish(hikeID: nil, stretches: [])
        measure()
    }

    private func measure() {
        cancelMeasurement()
        guard let hike = followed else { return }
        watchLine(of: hike)
        switch coloring {
        case .off:
            publish(hikeID: nil, stretches: [])
        case .difficulty:
            measureDifficulty(of: hike)
        case .elevation:
            measureSteepness(of: hike)
        }
    }

    private func measureDifficulty(of hike: Hike) {
        guard let provider else { return }
        // A stored breakdown with no grade in it has answered already, and
        // anything still drawn is from before an edit took the grades away.
        if let stored = hike.difficultyBreakdown, stored.surveyedFraction == 0 {
            publish(hikeID: nil, stretches: [])
            return
        }
        let line = lines.read(of: hike)
        start(for: hike.id) {
            let route = await line.route
            return await HikeTrailAnalysis.difficultyRuns(route: route, provider: provider).compactMap { run in
                run.category.shade.map { Stretch(shade: $0, coordinates: run.coordinates, meters: run.meters) }
            }
        }
    }

    private func measureSteepness(of hike: Hike) {
        let line = lines.read(of: hike)
        start(for: hike.id) {
            let route = await line.route
            return await RouteSteepness.measuredRuns(route: route).map { run in
                Stretch(shade: run.shade, coordinates: run.coordinates, meters: run.meters)
            }
        }
    }

    /// Measures the line again when it is replaced under the same hike. Armed
    /// before the line is read, so a write that lands after the read is a new one.
    private func watchLine(of hike: Hike) {
        lineWrite = lines.watch(hike) { [weak self] write in self?.lineDidChange(write) }
    }

    /// Takes the old line's colors off at once, then measures the new line.
    private func lineDidChange(_ write: SelectedLine.Write) {
        guard write === lineWrite else { return }
        publish(hikeID: nil, stretches: [])
        measure()
    }

    /// Runs `answer` and publishes it, unless something has replaced it by then.
    private func start(for hikeID: UUID, answer: @escaping @Sendable () async -> [Stretch]) {
        let started = generation
        measurement = Task { [weak self] in
            let answered = await answer()
            guard let self, !Task.isCancelled, started == generation else { return }
            publish(hikeID: hikeID, stretches: answered)
        }
    }

    private func cancelMeasurement() {
        generation &+= 1
        measurement?.cancel()
        measurement = nil
    }

    private func publish(hikeID: UUID?, stretches: [Stretch]) {
        // Nothing drawn and nothing to draw, so the map is not woken.
        if self.stretches.isEmpty, stretches.isEmpty, self.hikeID == hikeID { return }
        self.hikeID = hikeID
        self.stretches = stretches
        revision &+= 1
    }
}
