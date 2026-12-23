//
//  TrailDraftTracing.swift
//  OpenHikes
//
//  Drawing the route with a finger: whether the map is taking strokes, and
//  the strokes whose paths are still being found. `TrailStroke.swift` is what
//  a stroke becomes.
//
//  **Behind OpenHikes Pro**, by the owner's decision. The gate is here, so
//  that nothing that turns drawing on can forget it: ``toggle()`` is the only
//  way in, and each stroke is asked about again, for a subscription that
//  lapsed with the switch on.
//
//  **One line at a time, in the order they were drawn**: a second line drawn
//  from the first is put onto its paths after the first has been. Each is on
//  the route meanwhile (``TrailDraft/hold(_:)``).
//
//  **A line is read again if what it was read under has changed.** A graph
//  can take seconds to read, and an answer about hiking paths is no answer
//  for a route that has since become a drive.
//
//  ``isOn`` is read by the map's coordinator and by the hint's own leaf
//  (`TrailDraftFields.swift`), never by a screen's body. The queue is not
//  observed.
//

import DequeModule
import Foundation
import OpenHikesData

@Observable
final class TrailDraftTracing {
    /// Non-isolated, so that releasing the last reference never requires the
    /// main actor.
    nonisolated deinit { /* intentionally empty */ }

    /// Whether a finger on the maker's map draws a line.
    private(set) var isOn = false

    /// The lines whose paths are still being found, oldest first, each with
    /// where its answer goes.
    @ObservationIgnored private var queue: Deque<Waiting> = []

    @ObservationIgnored private let tracer: (any TrailStrokeTracing)?
    @ObservationIgnored private let entitlement: () -> MapEntitlementState
    @ObservationIgnored private var reader: Task<Void, Never>?
    @ObservationIgnored private var askForUnlock: (() -> Void)?

    /// - Parameter tracer: what finds a stroke's paths. `nil` for a preview or
    ///   a suite, where every stroke is kept as the stops it passes.
    /// - Parameter entitlement: what the subscription says, read at each tap.
    init(
        tracer: (any TrailStrokeTracing)? = nil,
        entitlement: @escaping () -> MapEntitlementState = { .entitled }
    ) {
        self.tracer = tracer
        self.entitlement = entitlement
    }

    private struct Waiting {
        let stroke: TrailStroke
        let followsPaths: () -> Bool
        let deliver: (TrailTrace) -> Void
    }

    /// The lines drawn whose paths have not been found, oldest first.
    var pending: [TrailStroke] { queue.map(\.stroke) }

    /// What a tap on the draw button would do. Turning drawing off is never
    /// refused, and while StoreKit has not answered a tap does nothing
    /// (``PaidFeatureTap``).
    var tap: PaidFeatureTap { isOn ? .allow : entitlement().paidFeatureTap }

    /// Where a refused tap asks for the paywall. Set by the view that can
    /// present one (``MapControlModals``).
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

    /// Stops taking strokes: what the maker closing does, so that the next
    /// opening pans.
    func turnOff() {
        guard isOn else { return }
        isOn = false
    }

    /// Takes one drawn line, and hands what it was found to be to `deliver` in
    /// its turn. Answers whether it was taken: not with drawing off, for a
    /// touch too short to be a line, or without the subscription.
    ///
    /// - Parameter followsPaths: whether the line is to follow paths, read as
    ///   its turn comes and again as its answer lands.
    /// - Parameter deliver: never called for a stroke that was cancelled.
    @discardableResult func add(
        _ stroke: TrailStroke,
        asking followsPaths: @escaping () -> Bool,
        deliver: @escaping (TrailTrace) -> Void
    ) -> Bool {
        guard isOn, stroke.isALine else { return false }
        guard entitlement().paidFeatureTap != .unlock else {
            isOn = false
            return false
        }
        queue.append(Waiting(stroke: stroke, followsPaths: followsPaths, deliver: deliver))
        guard reader == nil else { return true }
        reader = Task { [weak self] in
            while let next = self?.queue.first {
                let alongPaths = next.followsPaths()
                let trace = await Self.trace(next.stroke, followingPaths: alongPaths, using: self?.tracer)
                guard !Task.isCancelled, let self else { return }
                // Read under a mode or a switch that has changed since.
                guard next.followsPaths() == alongPaths else { continue }
                queue.removeFirst()
                next.deliver(trace)
            }
            self?.reader = nil
        }
        return true
    }

    /// Gives up on every stroke still waiting.
    func cancel() {
        reader?.cancel()
        reader = nil
        guard !queue.isEmpty else { return }
        queue = []
    }

    private static func trace(
        _ stroke: TrailStroke,
        followingPaths: Bool,
        using tracer: (any TrailStrokeTracing)?
    ) async -> TrailTrace {
        guard let tracer else { return .loose(stroke) }
        return await tracer.trace(stroke, followingPaths: followingPaths)
    }
}
