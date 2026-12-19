//
//  TrailDraftTracing.swift
//  OpenHikes
//
//  Drawing the route with a finger: whether the map is taking strokes, and
//  the strokes whose routes are still being worked out.
//
//  The maker's map means one thing by a touch at a time (`MapCoordinator+
//  RouteTap.swift`). With this on, a finger moved across it draws a line,
//  and when the finger lifts the line becomes stops and the ways between
//  them — see `TrailStroke.swift`. Off, which is how the maker opens, the
//  map pans as it always has.
//
//  ## Behind OpenHikes Pro
//
//  By the owner's decision. The gate is here rather than on the button that
//  asks, so nothing that turns drawing on can forget it: ``toggle()`` is the
//  only way in, and a stroke is refused again as it arrives, for a
//  subscription that lapsed with the switch on. A tap that is refused asks
//  for the paywall and changes nothing. While StoreKit has not answered the
//  tap does nothing at all, as a paid map's card does (``PaidFeatureTap``).
//
//  ## One stroke at a time, in the order they were drawn
//
//  A second line drawn while the first is being matched is usually drawn
//  *from* the first, and where it joins the route is read when its turn
//  comes (``TrailDraft/traceEnds(for:)``), after the first has landed. So the
//  strokes wait in a queue with one reader, as the legs do
//  (``TrailDraftController``). Each is on the map, dashed, until its route
//  replaces it.
//
//  ## Render isolation
//
//  The map's coordinator observes ``isOn`` and ``pending`` and draws both
//  itself. No SwiftUI body reads either — see *Render isolation, in
//  practice* in the repository instructions.
//

import Foundation
import OpenHikesData

@Observable
final class TrailDraftTracing {
    /// Non-isolated so releasing the last reference never requires proving
    /// we're on the main actor — see ``LocationManager``'s deinit for why.
    nonisolated deinit { /* intentionally empty */ }

    /// Whether a finger on the maker's map draws a line.
    private(set) var isOn = false

    /// The lines drawn whose routes have not landed, oldest first: what the
    /// map draws dashed.
    private(set) var pending: [TrailStroke] = []

    @ObservationIgnored private let tracer: (any TrailStrokeTracing)?
    @ObservationIgnored private let entitlement: () -> MapEntitlementState
    @ObservationIgnored private var reader: Task<Void, Never>?
    /// What each stroke in ``pending`` asks and where its route goes, in the
    /// same order. Each stroke keeps its own: the ends a line is joined to
    /// are that line's.
    @ObservationIgnored private var waiting: [Waiting] = []
    @ObservationIgnored private var askForUnlock: (() -> Void)?

    /// - Parameters:
    ///   - tracer: what turns a stroke into a route. `nil` for a preview or
    ///     a suite, where every stroke is kept as the stops it passes.
    ///   - entitlement: what the subscription says, read at each tap.
    init(
        tracer: (any TrailStrokeTracing)? = nil,
        entitlement: @escaping () -> MapEntitlementState = { .entitled }
    ) {
        self.tracer = tracer
        self.entitlement = entitlement
    }

    private struct Waiting {
        let question: () -> (ends: TrailTraceEnds, followingPaths: Bool)
        let deliver: (TrailTraceRoute) -> Void
    }

    /// What a tap on the draw button would do — see ``PaidFeatureTap``.
    /// Turning drawing off is never refused.
    var tap: PaidFeatureTap { isOn ? .allow : entitlement().paidFeatureTap }

    /// Where a refused tap asks for the paywall. Set by the view that can
    /// present one — see ``MapControlModals``.
    func onUnlockRequested(_ ask: @escaping () -> Void) {
        askForUnlock = ask
    }

    /// The draw button's tap: on, off, or the paywall.
    @discardableResult func toggle() -> PaidFeatureTap {
        let answer = tap
        switch answer {
        case .allow: isOn.toggle()
        case .unlock: askForUnlock?()
        case .wait: break
        }
        return answer
    }

    /// Stops taking strokes: what the maker closing does, so the next
    /// opening pans.
    func turnOff() {
        guard isOn else { return }
        isOn = false
    }

    /// Takes one drawn line, and hands its route to `deliver` when its turn
    /// has come and gone.
    ///
    /// - Parameters:
    ///   - question: what to ask about the stroke, read as its turn comes:
    ///     the route's ends as they are by then, and whether the line is to
    ///     follow paths.
    ///   - deliver: takes the route. Never called for a stroke that was
    ///     cancelled.
    func add(
        _ stroke: TrailStroke,
        asking question: @escaping () -> (ends: TrailTraceEnds, followingPaths: Bool),
        deliver: @escaping (TrailTraceRoute) -> Void
    ) {
        guard isOn, stroke.isALine else { return }
        guard entitlement().paidFeatureTap != .unlock else {
            isOn = false
            return
        }
        pending.append(stroke)
        waiting.append(Waiting(question: question, deliver: deliver))
        guard reader == nil else { return }
        reader = Task { [weak self] in
            while let next = self?.pending.first, let ask = self?.waiting.first {
                let asked = ask.question()
                let route = await Self.route(for: next, asked, using: self?.tracer)
                guard !Task.isCancelled, let self else { return }
                // Off the map and onto the route in one turn, so the dashed
                // line is never gone before its legs are there.
                pending.removeFirst()
                waiting.removeFirst()
                ask.deliver(route)
            }
            self?.reader = nil
        }
    }

    /// Gives up on every stroke still waiting: the drawing they were for has
    /// been thrown away or put down.
    func cancel() {
        reader?.cancel()
        reader = nil
        waiting = []
        guard !pending.isEmpty else { return }
        pending = []
    }

    private static func route(
        for stroke: TrailStroke,
        _ asked: (ends: TrailTraceEnds, followingPaths: Bool),
        using tracer: (any TrailStrokeTracing)?
    ) async -> TrailTraceRoute {
        guard let tracer else {
            return TrailTracePlan.route(for: TrailStrokeMatcher.loose(stroke), between: asked.ends)
        }
        return await tracer.route(for: stroke, between: asked.ends, followingPaths: asked.followingPaths)
    }
}
