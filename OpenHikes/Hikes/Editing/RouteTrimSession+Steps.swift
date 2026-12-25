//
//  RouteTrimSession+Steps.swift
//  OpenHikes
//
//  What *Edit Route* does to a line beyond cutting its ends. Each change is a
//  ``RouteStep``, made on the line the cuts leave.
//
//  - That is the line the hiker sees, so the cuts are kept as a step of their
//    own first (``RouteStep/trim(_:endPauses:)``), and the handles go back to
//    the ends of what is left. *Undo* gives them back as cuts.
//  - The same two handles pick a stretch out, and cut nothing while they do
//    (``RouteTrimSession/isSelectingStretch``).
//  - One change at a time (``RouteTrimSession/isMakingStep``): a step awaits a
//    path and the line measured again, and nothing else may change the line
//    meanwhile.
//  - A path is an answer to the line it was asked about. The handles can move
//    while it is found, and a step works in metres along its line, so one that
//    comes back to other ground is dropped (``StepGround``).
//

import CoreLocation
import Foundation
import OpenHikesData

extension RouteTrimSession {
    /// The furthest a junction bounds a pull from, so that a tug on a trail
    /// with no forks does not redraw an hour of it.
    static let maximumPullMeters = 3000.0

    var canMakeSteps: Bool { !isSaving && !isMakingStep }

    var canUndo: Bool { !steps.isEmpty && !isSelectingStretch && canMakeSteps }

    /// What a step would be made on. A path asked for on one is no answer on
    /// another.
    struct StepGround: Equatable {
        let revision: Int
        let start: Double
        let end: Double
        let pausesTakenOff: RouteTrim.EndPauses
        let isSelectingStretch: Bool
    }

    var stepGround: StepGround {
        StepGround(
            revision: lineRevision,
            start: startMeters,
            end: endMeters,
            pausesTakenOff: pausesTakenOff,
            isSelectingStretch: isSelectingStretch
        )
    }

    /// See ``RouteShape``.
    var returnsToItsStart: Bool {
        _ = lineRevision
        return line?.shape == .loop || line?.shape == .outAndBack
    }

    /// Only a loop can be begun anywhere: an out and back begun at its far end
    /// is the same walk the other way.
    var isLoop: Bool {
        _ = lineRevision
        return line?.shape == .loop
    }

    // MARK: Making a step

    /// Makes `step` on the line the cuts leave, keeping the cuts as a step
    /// first. One that changes nothing is not made.
    ///
    /// - Parameter ground: what the step was worked out on, for one that
    ///   waited for a path: it is made only on the same.
    @discardableResult private func make(_ step: RouteStep, on ground: StepGround? = nil) async -> Bool {
        let shown = sourcesRevision
        await settled()
        guard line != nil, !isSaving, shown == sourcesRevision, ground == nil || ground == stepGround else {
            return false
        }
        var next = steps
        if let range = trim { next.append(.trim(range, endPauses: pausesTakenOff)) }
        next.append(step)
        guard RouteSteps.pathCoordinateCount(of: next) <= RouteSteps.maximumPathCoordinates else {
            refuse(.tooMuchToKeep)
            return false
        }
        return await redraw(with: next, isNewStep: true)
    }

    /// Takes back the newest change: what the handles cut, which is newer than
    /// any step, or else the last step. A cut that became a step when that one
    /// was made is a cut again.
    func undo() async {
        guard canUndo else { return }
        guard trim == nil else {
            clearCuts()
            return
        }
        await holdingSteps { await redrawGivingBackCut(of: steps.dropLast()) }
    }

    /// A cut that `made` ends on goes back to the handles.
    private func redrawGivingBackCut(of made: [RouteStep]) async {
        guard case let .trim(range, endPauses)? = made.last else {
            await redraw(with: made)
            return
        }
        await redraw(with: made.dropLast(), cuts: EditedLine.Cuts(range: range, takingOff: endPauses))
    }

    // MARK: A stretch

    /// On the middle third of the line the cuts leave.
    func beginStretch() async {
        guard line != nil, canMakeSteps, !isSelectingStretch else { return }
        await holdingSteps {
            var next = steps
            if let range = trim { next.append(.trim(range, endPauses: pausesTakenOff)) }
            guard await redraw(with: next, selectingStretch: true) else { return }
            let total = totalMeters
            select((total / Self.thirds)...(total * 2 / Self.thirds))
        }
    }

    private static let thirds = 3.0

    /// Leaves the stretch as it was, and gives the handles back to the cuts.
    /// The steps end on a cut only where ``beginStretch()`` put it there: a
    /// step is made after its cut, and nothing is saved while a stretch is
    /// picked out.
    func endStretch() async {
        guard isSelectingStretch, !isSaving else { return }
        await holdingSteps { await redrawGivingBackCut(of: steps) }
    }

    func straightenStretch() async {
        guard isSelectingStretch, canMakeSteps else { return }
        await holdingSteps { await make(.replace(keptRange, with: .straight)) }
    }

    /// As a pause is: no distance and no trail. Not the whole line, which
    /// would leave none.
    func takeOutStretch() async {
        guard isSelectingStretch, canMakeSteps, !picksWholeLine else { return }
        await holdingSteps { await make(.pause(keptRange)) }
    }

    func followTrailsAcrossStretch() async {
        guard isSelectingStretch, canMakeSteps,
              let from = spot(of: .start)?.coordinate, let to = spot(of: .end)?.coordinate
        else { return }
        guard let router = routing?.router else {
            refuse(.noMappedWay)
            return
        }
        await holdingSteps { await follow(from: from, to: to, using: router) }
    }

    private func follow(
        from: CLLocationCoordinate2D,
        to: CLLocationCoordinate2D,
        using router: any TrailLegRouting
    ) async {
        let asked = stepGround
        isRouting = true
        let found = await RouteReroute.way(from: from, to: to, using: router)
        isRouting = false
        guard let way = found else { return }
        // A handle moved meanwhile is a new question.
        guard stepGround == asked else { return }
        guard way.isMapped else {
            refuse(.noMappedWay)
            return
        }
        await make(.replace(asked.start...asked.end, with: RoutePath(way.coordinates)), on: asked)
    }

    // MARK: The whole line

    func reverse() async {
        guard canMakeSteps, !isSelectingStretch else { return }
        await holdingSteps { await make(.reverse) }
    }

    /// Not a line that already ends where it began, which would be walked all
    /// over again to get there.
    func goOutAndBack() async {
        guard canMakeSteps, !isSelectingStretch, !keptEndsMeet else { return }
        await holdingSteps { await make(.outAndBack) }
    }

    /// Along mapped trails where there are any between the ends, and straight
    /// where there are none.
    func closeLoop() async {
        guard canMakeSteps, !isSelectingStretch, !keptEndsMeet,
              let from = spot(of: .end)?.coordinate, let to = spot(of: .start)?.coordinate
        else { return }
        await holdingSteps {
            let asked = stepGround
            var path = RoutePath.straight
            if let router = routing?.router {
                isRouting = true
                let way = await RouteReroute.way(from: from, to: to, using: router)
                isRouting = false
                guard let way else { return }
                if way.isMapped { path = RoutePath(way.coordinates) }
            }
            await make(.closeLoop(path), on: asked)
        }
    }

    /// What the cut took off the start goes on after the end, so it is not
    /// kept as a cut.
    func startLoopAtCut() async {
        guard canStartLoopAtCut, canMakeSteps else { return }
        await holdingSteps { await redraw(with: steps + [.startAt(startMeters)]) }
    }

    // MARK: A pull on the map

    /// Read once for each line. Nothing where the graph cannot be had, and a
    /// pull is then bounded by the map's reach.
    func findJunctions() async {
        guard let line, let graph = routing?.graph, junctionMeters.isEmpty else { return }
        let revision = lineRevision
        let found = (try? await TrailJunctionFinder.passDistances(along: line.profile, from: graph)) ?? []
        guard revision == lineRevision else { return }
        junctionMeters = found
    }

    /// The stretch a pull `meters` along the line redraws: from the junction
    /// before it to the one after, because a reroute is a choice between two
    /// ways at a fork.
    ///
    /// - Parameter reach: how far either side to go where no junction is near:
    ///   the map's, by its zoom.
    func pullBounds(around meters: Double, reach: Double) -> ClosedRange<Double>? {
        guard line != nil, !isSelectingStretch, canMakeSteps else { return nil }
        let kept = keptRange
        let margin = Self.minimumStretchMeters / 2
        guard meters > kept.lowerBound + margin, meters < kept.upperBound - margin else { return nil }
        let before = junctionMeters.last { $0 <= meters - margin && meters - $0 <= Self.maximumPullMeters }
        let after = junctionMeters.first { $0 >= meters + margin && $0 - meters <= Self.maximumPullMeters }
        let lower = max(before ?? (meters - max(reach, margin)), kept.lowerBound)
        let upper = min(after ?? (meters + max(reach, margin)), kept.upperBound)
        return upper > lower ? lower...upper : nil
    }

    /// Draws `stretch` through `via`: along mapped trails, or straight where
    /// the router has no way.
    ///
    /// - Parameters:
    /// - stretch: in metres, from ``pullBounds(around:reach:)``.
    /// - ground: what `stretch` was measured on, when that was before now: a
    ///   pull takes hold of the line before it lets go.
    @discardableResult func reroute(
        _ stretch: ClosedRange<Double>,
        through via: CLLocationCoordinate2D,
        on ground: StepGround? = nil
    ) async -> Bool {
        let asked = ground ?? stepGround
        guard let line, canMakeSteps, !isSelectingStretch, asked == stepGround else { return false }
        // Across a pause at an edge, the walk's side of it: see
        // `RouteStep.swift`.
        let from = line.spot(of: .start, at: stretch.lowerBound, takingOffPause: true).coordinate
        let to = line.spot(of: .end, at: stretch.upperBound, takingOffPause: true).coordinate
        let begins = cuts(.start) ? startMeters : 0
        let made = (stretch.lowerBound - begins)...(stretch.upperBound - begins)
        return await holdingSteps {
            var coordinates = [via]
            if let router = routing?.router {
                isRouting = true
                let way = await RouteReroute.way(from: from, to: to, using: router, through: via)
                isRouting = false
                guard let way else { return false }
                coordinates = way.coordinates
            }
            return await make(.replace(made, with: RoutePath(coordinates)), on: asked)
        } ?? false
    }
}
