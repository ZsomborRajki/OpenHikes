//
//  DisplayedRoute.swift
//  OpenHikes
//
//  What the map draws: the route's geometry, projected off the main actor and
//  keyed by id and revision, and, apart from it, the route's live appearance,
//  which changes at drag frequency and is kept out of SwiftUI.
//

import CoreLocation
import Observation
import OpenHikesData
import OpenHikesShared
import SwiftUI

struct DisplayedRoute: Equatable {
    let id: UUID
    let coordinates: [CLLocationCoordinate2D]
    /// The stretches of `coordinates` that were inferred rather than measured,
    /// drawn as overlays of their own: see ``RouteProvenance``.
    let inferredSegments: [[CLLocationCoordinate2D]]
    /// The stretches of `coordinates` the recording was paused across, drawn as
    /// overlays of their own: see ``RouteBoundary``.
    let pausedSegments: [[CLLocationCoordinate2D]]
    /// `coordinates` cut at their pauses, where the route line is cut too.
    let runs: TrailRuns
    /// Which projection of the hike's line this is. *Edit Route* and mirroring
    /// replace a line under its hike's id, so the id alone cannot say whether the
    /// map's polyline is still the right one.
    let revision: Int

    /// The defaults are a fully measured line with no pause.
    init(
        id: UUID,
        coordinates: [CLLocationCoordinate2D],
        inferredSegments: [[CLLocationCoordinate2D]] = [],
        pausedSegments: [[CLLocationCoordinate2D]] = [],
        runs: TrailRuns? = nil,
        revision: Int = 0
    ) {
        self.id = id
        self.coordinates = coordinates
        self.inferredSegments = inferredSegments
        self.pausedSegments = pausedSegments
        self.runs = runs ?? TrailRuns(pointCount: coordinates.count, pauseIndices: [])
        self.revision = revision
    }

    /// The coordinates and what is derived from them change only with `id` or
    /// `revision`, so comparing those spares a long diff on every update.
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.id == rhs.id && lhs.revision == rhs.revision
    }

    /// The finished route to draw for the current selection, or `nil` until its
    /// projection has landed.
    ///
    /// What it reads, `id`, `isRecording` and the cache, decides how often the
    /// root view runs, and `RouteAppearanceIsolationTests` observes that set.
    /// `route` is not in it.
    static func forSelection(
        _ hike: Hike?,
        cache: DisplayedRouteCoordinateCache,
        recordingPresented: Bool = false
    ) -> Self? {
        guard !recordingPresented, let hike, !hike.isRecording,
              let drawn = cache.drawnRoute(for: hike) else { return nil }
        return Self(
            id: hike.id,
            coordinates: drawn.coordinates,
            inferredSegments: drawn.inferredSegments,
            pausedSegments: drawn.pausedSegments,
            runs: drawn.runs,
            revision: drawn.revision
        )
    }
}

/// The selected route's Core Location projection, made off the main actor from
/// the selection's change handler. The body only reads what has landed, which
/// is the one observable write a projection makes. Recording drafts never
/// enter.
///
/// The line comes from ``SelectedLine``, which also says when it has been
/// replaced. Each projection carries the generation it was started under as
/// its ``DrawnRoute/revision``, which tells the map its polyline is stale. The
/// body registers nothing of the line: that would only add a pass that is
/// handed the old one again.
@Observable
final class DisplayedRouteCoordinateCache {
    nonisolated deinit { /* intentionally empty */ }

    nonisolated struct DrawnRoute: Sendable {
        let coordinates: [CLLocationCoordinate2D]
        let inferredSegments: [[CLLocationCoordinate2D]]
        let pausedSegments: [[CLLocationCoordinate2D]]
        let runs: TrailRuns
        /// The generation the projection was started under. Never zero, the
        /// revision of a ``DisplayedRoute`` no cache projected.
        let revision: Int

        /// The line and the stretches the map draws differently, together, from one
        /// walk of the route.
        init(route: [RouteCoordinate], revision: Int) {
            coordinates = route.map(\.clCoordinate)
            inferredSegments = route.inferredSegments
            pausedSegments = route.pausedSegments
            runs = route.trailRuns
            self.revision = revision
        }
    }

    struct Prepared {
        let hikeID: UUID
        let route: DrawnRoute
    }

    /// The one property the root body observes: written when a projection lands
    /// and when the selection clears.
    private var prepared: Prepared?

    /// The hike the projection belongs to, or is being made for.
    @ObservationIgnored private var hikeID: UUID?
    /// That hike itself, so a write to its line can be projected again.
    @ObservationIgnored private var projectedHike: Hike?
    @ObservationIgnored private var lines: SelectedLine?
    /// Identifies the current request, so a projection in flight for an earlier
    /// selection or line is dropped.
    @ObservationIgnored private var generation = 0
    /// Raised by the first change to the line after it was read for the
    /// projection, so a projection of the old one is dropped.
    @ObservationIgnored private var routeWrite = SelectedLine.Write()
    /// The projection in flight, if any. Readable so a suite can wait on the
    /// effect.
    @ObservationIgnored private(set) var preparation: Task<Void, Never>?
    /// What a projection is, as a seam so a suite can see which thread made it.
    @ObservationIgnored private let build: @Sendable ([RouteCoordinate], Int) -> DrawnRoute

    init(build: @escaping @Sendable ([RouteCoordinate], Int) -> DrawnRoute = DrawnRoute.init(route:revision:)) {
        self.build = build
    }

    /// `hike`'s projection once it has landed, and nothing until then. A new line
    /// replaces the old one only when its own projection lands.
    func drawnRoute(for hike: Hike) -> DrawnRoute? {
        guard let prepared, prepared.hikeID == hike.id else { return nil }
        return prepared.route
    }

    /// Starts projecting `hike`'s route, as `lines` reads it, or clears the cache
    /// with `nil`. Called from the selection's change handler, never from a body.
    /// A recording's draft is left alone: its line is the recorder's to draw.
    func prepare(for hike: Hike?, from lines: SelectedLine) {
        self.lines = lines
        guard let hike else {
            clear()
            return
        }
        guard !hike.isRecording, hike.id != hikeID else { return }
        project(hike)
    }

    /// Projects `hike`'s line as it stands, replacing any projection in flight.
    private func project(_ hike: Hike) {
        guard let lines else { return }
        hikeID = hike.id
        projectedHike = hike
        generation &+= 1
        let started = generation
        let id = hike.id
        // Armed before the read, so a write that lands after it is a new line
        // rather than one this projection already holds.
        let write = watchLine(of: hike, in: lines)
        let line = lines.read(of: hike)
        let makeDrawnRoute = build
        preparation = Task { [weak self] in
            let drawn = await Self.projectOffMain(line, revision: started, build: makeDrawnRoute)
            guard let self, started == generation, !write.isRaised else { return }
            prepared = Prepared(hikeID: id, route: drawn)
        }
    }

    /// Projects the line again when it is replaced under the same hike, which no
    /// change of selection announces.
    private func watchLine(of hike: Hike, in lines: SelectedLine) -> SelectedLine.Write {
        let write = lines.watch(hike) { [weak self] write in self?.lineDidChange(write) }
        routeWrite = write
        return write
    }

    private func lineDidChange(_ write: SelectedLine.Write) {
        guard write === routeWrite, let projectedHike else { return }
        project(projectedHike)
    }

    /// Projects `line` off the main actor, where the read is waited for too.
    ///
    /// `@concurrent`, because a `nonisolated async` function runs on its caller's
    /// executor, and the caller is the main actor.
    @concurrent
    nonisolated static func projectOffMain(
        _ line: SelectedLine.Read,
        revision: Int,
        build: @Sendable ([RouteCoordinate], Int) -> DrawnRoute
    ) async -> DrawnRoute {
        assertOffMainThread("Projecting the selected route must stay off the main thread")
        let route = await line.route
        return build(route, revision)
    }

    private func clear() {
        generation &+= 1
        hikeID = nil
        projectedHike = nil
        routeWrite = SelectedLine.Write()
        preparation = nil
        // `Prepared` is not `Equatable`, so Observation would notify the body for
        // a `nil` written over `nil`.
        if prepared != nil { prepared = nil }
    }
}

/// The drawn route's tint, width, line pattern and border, which the map
/// observes directly, so a color well's or a slider's drag renders no view.
///
/// The hike stays the source of truth: this follows it and is never written
/// beside it.
@Observable
final class RouteStyle {
    /// Nonisolated because dropping one off the main actor, as Swift Testing's
    /// cooperative pool does with a suite's, traps in `MainActor.assumeIsolated`.
    /// Nothing here needs the actor.
    nonisolated deinit { /* intentionally empty */ }

    /// `Hike.tint`'s own fallback and `Hike`'s own initial width.
    static let defaultTint: Color = .green
    static let defaultWidth: Double = 3
    static let defaultPattern: RouteLinePattern = .default
    /// What the empty ``Hike/routeBorderHex`` every hike starts with resolves to:
    /// black, or white over a map drawn dark. Opaque, so a line reads against any
    /// map and against the stretches it is colored by.
    static func defaultBorder(onDarkMap isDark: Bool) -> Color { isDark ? .white : .black }

    /// Written only through ``apply(tint:width:pattern:border:)``.
    ///
    /// SwiftData notifies on a write that changes nothing. What stops it here is
    /// Observation, which skips an equal write to an `Equatable` property; the
    /// `if`s in `apply` only back up that undocumented behavior. `an equal write
    /// to the map's appearance types notifies nobody` in `ObservationCostTests`
    /// goes red if it changes.
    private(set) var tint: Color = defaultTint
    private(set) var width: Double = defaultWidth
    private(set) var pattern: RouteLinePattern = defaultPattern
    /// `nil` until the hiker picks one, and then the map's own, which changes
    /// under a line already drawn and so is resolved there
    /// (`MapCoordinator+LineOutlines.swift`).
    private(set) var border: Color?

    /// Identifies the current registration, which can only be cancelled by
    /// ignoring it. It keeps a stale callback from arming a second registration,
    /// or every later write would be applied once per hike ever followed, which
    /// `RouteStyleTrackingTests` holds through ``appliedCount``.
    @ObservationIgnored private var generation = 0

    /// How many times ``apply(tint:width:pattern:border:)`` has run. A seam: a
    /// duplicated apply writes equal values, which Observation drops, so only the
    /// amount of work shows it.
    @ObservationIgnored private(set) var appliedCount = 0

    /// The hike being tracked. Readable so a test can see that following `nil`
    /// lets go of it.
    @ObservationIgnored private(set) var trackedHike: Hike?

    /// Tracks `hike`'s appearance, or resets to the defaults with `nil`. Called
    /// from the selection's change handler, never from a body.
    func follow(_ hike: Hike?) {
        generation &+= 1
        guard let hike else {
            // A style told to follow nothing must not keep a hike of the store.
            trackedHike = nil
            apply(
                tint: Self.defaultTint,
                width: Self.defaultWidth,
                pattern: Self.defaultPattern,
                border: nil
            )
            return
        }
        apply(tint: hike.tint, width: hike.routeWidth, pattern: hike.routeLinePattern, border: hike.pickedRouteBorder)
        trackedHike = hike
        track(generation: generation)
    }

    /// Observes the followed hike's appearance and re-registers after each
    /// notification. The values are read again in the callback, so two writes in
    /// one turn still end on the latest.
    private func track(generation: Int) {
        guard let hike = trackedHike else { return }
        reobserving(self) {
            _ = hike.tint
            _ = hike.routeWidth
            _ = hike.routeLinePatternID
            _ = hike.routeBorderHex
        } onChange: { route in
            guard generation == route.generation, let followed = route.trackedHike else { return }
            route.apply(
                tint: followed.tint,
                width: followed.routeWidth,
                pattern: followed.routeLinePattern,
                border: followed.pickedRouteBorder
            )
            route.track(generation: generation)
        }
    }

    private func apply(tint: Color, width: Double, pattern: RouteLinePattern, border: Color?) {
        appliedCount &+= 1
        if self.tint != tint { self.tint = tint }
        if self.width != width { self.width = width }
        if self.pattern != pattern { self.pattern = pattern }
        if self.border != border { self.border = border }
    }
}
