//
//  RouteTrimSession.swift
//  OpenHikes
//
//  One visit to *Edit Route*: the whole line it works on, where the two cuts
//  stand on it, how each stretch to check is answered, and what the map draws
//  of all three.
//
//  The line is not the one the hike has now but the one it was saved with,
//  under the answers that stand, with the hike's trim as two cuts on it: see
//  ``RouteEditSources``.
//
//  ``SheetPresentation`` keeps a visit while the screen's route is on the path,
//  so that a turn of the phone keeps the cuts. The pop ends it, which takes its
//  handles off the map.
//
//  The cuts move at drag frequency. The map reads them directly, and in the
//  sheet only the leaf views that draw them do.
//

import Algorithms
import CoreLocation
import Foundation
import MapKit
import OpenHikesData
import RealModule

@Observable
final class RouteTrimSession: SheetSession {
    typealias Measuring = @concurrent @Sendable (RouteEditSources, RouteAssembly?, [RouteStep]) async throws
        -> RouteTrimLine
    typealias Editing = @concurrent @Sendable (@Sendable () -> EditedLine?) async -> EditedLine?

    /// The least a trim may leave.
    static let minimumKeptMeters = 50.0
    /// How near its end of the line a cut counts as standing on it.
    static let endToleranceMeters = 0.5
    /// The least a stretch picked out may be. Less than a trim leaves, because
    /// a tangle of fixes at a rest is worth straightening.
    static let minimumStretchMeters = 10.0

    /// Moves when the whole line is put together anew, which is when the map
    /// and the screen read ``line``.
    private(set) var lineRevision = 0
    @ObservationIgnored private(set) var line: RouteTrimLine?
    /// Tells the same hike from a new one, and is what a save compares
    /// against.
    @ObservationIgnored private(set) var sources: RouteEditSources?
    /// Moves each time the visit starts over on new ``sources``, once they are
    /// in place. Whatever waits for something worked out from them compares
    /// this, and not ``loads``, which moves while the old ones still stand.
    /// *Save* and *Looks Good* name the one they were drawn over: see
    /// ``isUnchanged(since:in:)``.
    private(set) var sourcesRevision = 0

    /// In metres along ``line``.
    private(set) var startMeters = 0.0
    private(set) var endMeters = 0.0
    /// The pauses on the line's own ends that the cuts take off, which no
    /// distance can say: see ``RouteTrim/EndPauses``. Only ``takeOff(_:at:)``
    /// sets one, and moving that handle by hand clears it.
    private(set) var pausesTakenOff: RouteTrim.EndPauses = []

    /// What has been done to the whole line beyond its cuts, in order: see
    /// ``RouteStep``. The hike's own when the visit opens.
    var steps: [RouteStep] {
        _ = lineRevision
        return line?.steps ?? []
    }
    /// Whether the handles pick a stretch out. The cuts are a step by then, so
    /// nothing reads the handles as cuts.
    private(set) var isSelectingStretch = false
    /// Whether the line the cuts leave ends where it began
    /// (``RouteSteps/endsMeet(_:)``), with nothing to double back or close.
    /// Kept, not worked out, so a dragged handle wakes the menu that reads it
    /// only when it turns.
    private(set) var keptEndsMeet = false
    /// Whether the stretch picked out is the whole line, which cannot be taken
    /// out. Kept as ``keptEndsMeet`` is.
    private(set) var picksWholeLine = false
    /// Whether the line is a loop cut at its start alone, so that it could
    /// begin there instead. Kept as ``keptEndsMeet`` is.
    private(set) var canStartLoopAtCut = false
    /// Whether a path is being asked for. Shows a spinner, and holds nothing:
    /// ``isMakingStep`` does.
    var isRouting = false
    /// Whether a step is being worked out, which holds every control that
    /// changes the line: each change is made on the line the one before it
    /// left.
    private(set) var isMakingStep = false

    /// The stretches to check, as the hiker has answered them. An answer is
    /// here at once, and the line catches up: see ``settled()``.
    private(set) var checks: [RouteCheck] = []
    /// The stretch the map picks out.
    private(set) var focusedCheckID: Int?
    /// See ``RouteEdit/isOwedALook``.
    private(set) var isOwedALook = false
    /// What *Revert to Original* is offered for. A record that no longer
    /// describes the hike's line has none.
    private(set) var hasOriginal = false
    /// The length of the line the hike has now, which the figures are measured
    /// against.
    @ObservationIgnored private(set) var currentLengthMeters = 0.0
    /// Its recorded time, carried through its steps: see
    /// ``EditedLine/recordedSeconds(of:cutTo:)``.
    @ObservationIgnored private(set) var currentRecordedSeconds: TimeInterval = 0
    /// How long each stretch is under each of its answers, by the stretch's
    /// id.
    @ObservationIgnored private(set) var choiceMeters: [Int: [RouteCheck.Choice: Double]] = [:]
    /// The stretches of the hike's own line that this visit has replaced. The
    /// map still draws that line, so it covers them.
    @ObservationIgnored private(set) var staleStretches: [[CLLocationCoordinate2D]] = []

    /// Holds the buttons.
    var isSaving = false
    /// Why a change, or the route itself, was refused, while its alert is up:
    /// see ``refuse(_:)``.
    private(set) var refusal: RouteEditRefusal?

    /// The Health replacement the last save started, kept for a suite to wait
    /// on.
    @ObservationIgnored var workoutReplacement: Task<Void, Never>?

    /// How a line is measured. A suite can hold the answer back.
    @ObservationIgnored var measure: Measuring = RouteTrimLine.measuring(_:under:steps:)
    /// Works out what a save writes, off the main actor. A suite can hold it
    /// back.
    @ObservationIgnored var edit: Editing = { work in work() }

    @ObservationIgnored private weak var preview: RouteTrimPreview?
    @ObservationIgnored private(set) var isEnded = false
    /// Which load is the newest, so an older one that lands late is dropped.
    @ObservationIgnored private var loads = 0
    /// The rebuild under way, and which is the newest: see ``catchUp()``.
    @ObservationIgnored private var rebuilding: Task<Void, Never>?
    @ObservationIgnored private var rebuilds = 0
    /// Where each cut was last placed, and on which line. An answer moves a
    /// cut from here and not from where the last answer left it, so an answer
    /// changed back puts the cut back.
    @ObservationIgnored private var anchors: [RouteTrimHandle: (line: RouteTrimLine, meters: Double)] = [:]
    /// The ends already cut when the visit opened: see
    /// ``EditedLine/ClockEnd``.
    @ObservationIgnored private(set) var cutWhenLoaded: Set<RouteTrimHandle> = []
    /// Whether nothing was cut off the line the map draws for the hike.
    @ObservationIgnored private var ownLineIsWhole = true
    /// `nil` on a launch with no router, where a stretch can still be
    /// straightened or taken out: see ``RouteReroute``.
    @ObservationIgnored var routing: RouteReroute.Services?
    /// In metres along the line, once known: what bounds a pull on the map.
    @ObservationIgnored var junctionMeters: [Double] = []
    @ObservationIgnored private var junctionSearch: Task<Void, Never>?

    var totalMeters: Double { line?.totalMeters ?? 0 }

    var isTrimmed: Bool { cuts(.start) || cuts(.end) }

    var keptRange: ClosedRange<Double> { startMeters...max(startMeters, endMeters) }

    /// As a save stores them: `nil` while neither takes anything off.
    var trim: ClosedRange<Double>? { isTrimmed ? keptRange : nil }

    var assembly: RouteAssembly? {
        guard var pieces = sources?.edit?.assembly else { return nil }
        pieces.checks = checks
        return pieces
    }

    /// Whether a save would change the hike. Not while a stretch is being
    /// picked out.
    var hasChanges: Bool {
        // Read before anything can return: the Save button asks before the
        // line has loaded, and Observation tells it only of what it read then.
        _ = lineRevision
        guard let sources, line != nil, !isSelectingStretch else { return false }
        return steps != (sources.edit?.routeSteps ?? [])
            || checks != (sources.edit?.assembly?.checks ?? [])
            || !Self.isSame(trim, sources.edit?.trim)
            || pausesTakenOff != (sources.edit?.endPausesTakenOff ?? [])
    }

    /// Whether the line on screen is the hike's own, which *Looks Good* is
    /// for. Not the opposite of ``hasChanges``, which a stretch being picked
    /// out turns off over changes still unsaved.
    var isAsSaved: Bool { !isSelectingStretch && !hasChanges }

    /// Whether the map has to draw the kept line itself, because the hike's
    /// own line there is another: cut before, stepped, or answered otherwise.
    var drawsKeptLine: Bool {
        guard let sources, let line else { return false }
        return !ownLineIsWhole || line.steps != (sources.edit?.routeSteps ?? [])
            || line.choices != RouteTrimLine.choices(of: sources.edit?.assembly?.checks ?? [])
    }

    /// See ``RouteEditSources/choices(of:)``.
    func choices(of check: RouteCheck) -> [RouteCheck.Choice] {
        sources?.choices(of: check) ?? check.availableChoices
    }

    /// Whether two trims are the same cuts, each end within
    /// ``endToleranceMeters``.
    static func isSame(_ one: ClosedRange<Double>?, _ other: ClosedRange<Double>?) -> Bool {
        guard let one, let other else { return one == nil && other == nil }
        return isSameEnd(one.lowerBound, other.lowerBound) && isSameEnd(one.upperBound, other.upperBound)
    }

    /// Never for an end that is not finite: `isApproximatelyEqual` calls two
    /// equal infinities equal.
    private static func isSameEnd(_ one: Double, _ other: Double) -> Bool {
        one.isFinite && other.isFinite
            && one.isApproximatelyEqual(to: other, absoluteTolerance: endToleranceMeters)
    }

    // MARK: The line

    /// Starts over on `sources`. The same ones again change nothing, so coming
    /// back to the screen keeps what was moved.
    func load(_ sources: RouteEditSources) async {
        // What a newer edit overtook while it was being read is no reason to
        // refuse the route as it is now.
        guard sources.current.count > 1, sources != self.sources, !Task.isCancelled else { return }
        if sources.isUnreadable {
            refuse(.newerVersion)
            return
        }
        if sources.isMissingOriginal || sources.isMissingTrace {
            refuse(.notHereYet)
            return
        }
        loads += 1
        let mine = loads
        let saved = sources.edit?.assembly
        guard let measured = try? await measure(sources, saved, sources.edit?.routeSteps ?? []),
              !Task.isCancelled, mine == loads
        else { return }
        // Before anything is shown: the list draws each answer's length as
        // soon as it has the answers.
        let lengths = await Self.lengths(in: sources, measured: measured)
        guard !Task.isCancelled, mine == loads else { return }
        (currentLengthMeters, choiceMeters, currentRecordedSeconds) = lengths
        self.sources = sources
        sourcesRevision += 1
        checks = saved?.checks ?? []
        isSelectingStretch = false
        junctionMeters = []
        isOwedALook = sources.edit?.isOwedALook ?? false
        hasOriginal = sources.edit?.original != nil
        focusedCheckID = nil
        staleStretches = []
        ownLineIsWhole = measured.route == sources.current
        line = measured
        let stored = sources.edit?.trim
        startMeters = min(max(stored?.lowerBound ?? 0, 0), measured.totalMeters)
        endMeters = min(max(stored?.upperBound ?? measured.totalMeters, startMeters), measured.totalMeters)
        pausesTakenOff = sources.edit?.endPausesTakenOff ?? []
        anchors = [.start: (measured, startMeters), .end: (measured, endMeters)]
        cutWhenLoaded = Set([RouteTrimHandle.start, .end].filter { cuts($0) }).union(measured.applied.movedEnds)
        noteCuts()
        lineRevision += 1
        lookForJunctions()
    }

    /// Nothing waits for it.
    private func lookForJunctions() {
        junctionSearch?.cancel()
        junctionSearch = Task { [weak self] in await self?.findJunctions() }
    }

    // MARK: The cuts

    func position(of handle: RouteTrimHandle) -> Double {
        switch handle {
        case .start: startMeters
        case .end: endMeters
        }
    }

    /// What VoiceOver calls a handle, on the chart and on the map.
    func accessibilityLabel(of handle: RouteTrimHandle) -> String {
        switch (handle, isSelectingStretch) {
        case (.start, false): String(localized: "Start of route")
        case (.end, false): String(localized: "End of route")
        case (.start, true): String(localized: "Start of stretch")
        case (.end, true): String(localized: "End of stretch")
        }
    }

    /// How far along the line it says the handle stands.
    func accessibilityValue(of handle: RouteTrimHandle) -> String {
        HikeFormat.spokenLength(position(of: handle))
    }

    /// Whether the cut takes anything off, a pause on its end of the line
    /// included.
    func cuts(_ handle: RouteTrimHandle) -> Bool {
        guard !isSelectingStretch else { return false }
        return handle.isCut(at: position(of: handle), alongWholeOf: totalMeters, takingOff: pausesTakenOff)
    }

    /// Moves one cut, held short of the other and inside the line. A handle
    /// moved by hand no longer takes off a pause on its end. One left where it
    /// was moves nothing, as the chart's drag does on the way down.
    func move(_ handle: RouteTrimHandle, to meters: Double) {
        let total = totalMeters
        guard total > 0, meters.isFinite else { return }
        let gap = min(isSelectingStretch ? Self.minimumStretchMeters : Self.minimumKeptMeters, total)
        let before = position(of: handle)
        switch handle {
        case .start: startMeters = min(max(meters, 0), max(endMeters - gap, 0))
        case .end: endMeters = max(min(meters, total), min(startMeters + gap, total))
        }
        let moved = position(of: handle)
        guard moved != before else { return }
        if let line { anchors[handle] = (line, moved) }
        if pausesTakenOff.contains(handle.endPause) { pausesTakenOff.remove(handle.endPause) }
        noteCuts()
    }

    /// Writes what is read in place of the cuts: see ``keptEndsMeet``.
    private func noteCuts() {
        guard let line, let start = keptSpot(of: .start), let end = keptSpot(of: .end) else { return }
        keptEndsMeet = RouteSteps.endsMeet(start.coordinate, end.coordinate)
        picksWholeLine = isSelectingStretch && startMeters <= Self.endToleranceMeters
            && endMeters >= line.totalMeters - Self.endToleranceMeters
        canStartLoopAtCut = line.shape == .loop && !isSelectingStretch && cuts(.start) && !cuts(.end)
            && pausesTakenOff.isEmpty
    }

    /// Runs `change` as the one change under way: see ``isMakingStep``. `nil`
    /// when another is.
    @discardableResult func holdingSteps<Result>(_ change: () async -> Result) async -> Result? {
        guard !isMakingStep else { return nil }
        isMakingStep = true
        defer { isMakingStep = false }
        return await change()
    }

    /// Cuts `stretch` off its end of the line, for the offer under *Not on
    /// Foot*.
    ///
    /// A drive with only the fix after it left has no length on the line, so
    /// the cut stands on the line's end and takes off the pause.
    func takeOff(_ stretch: RouteCarriedEnds.Stretch, at handle: RouteTrimHandle) {
        let edge = Self.innerEdge(of: stretch, at: handle)
        move(handle, to: edge)
        let isOnTheEnd = switch handle {
        case .start: edge <= 0
        case .end: edge >= totalMeters
        }
        if isOnTheEnd {
            pausesTakenOff.insert(handle.endPause)
            noteCuts()
        }
    }

    /// Whether the cut at `handle` already takes `stretch` off.
    func hasTakenOff(_ stretch: RouteCarriedEnds.Stretch, at handle: RouteTrimHandle) -> Bool {
        let edge = Self.innerEdge(of: stretch, at: handle)
        let isPast = switch handle {
        case .start: startMeters >= edge
        case .end: endMeters <= edge
        }
        return isPast && cuts(handle)
    }

    /// Where the walk begins or ends.
    private static func innerEdge(of stretch: RouteCarriedEnds.Stretch, at handle: RouteTrimHandle) -> Double {
        switch handle {
        case .start: stretch.range.upperBound
        case .end: stretch.range.lowerBound
        }
    }

    /// Slides one cut along the line towards a finger on the map.
    func move(_ handle: RouteTrimHandle, toward coordinate: CLLocationCoordinate2D) {
        guard let meters = line?.distance(nearest: coordinate, around: position(of: handle)) else { return }
        move(handle, to: meters)
    }

    // MARK: The map

    /// An ended visit is never shown again: the pop that ended it builds its
    /// screen once more on the way out.
    func show(on preview: RouteTrimPreview) {
        guard !isEnded else { return }
        self.preview = preview
        preview.present(self)
    }

    /// For good. Also stops the search for junctions, which may be asking
    /// Overpass.
    func end() {
        isEnded = true
        junctionSearch?.cancel()
        preview?.withdraw(self)
    }
}

// In this file, because it writes the state the class keeps private.
extension RouteTrimSession {
    // MARK: Refusing

    /// Raises the alert, or changes what the one that is up answers for. A
    /// refused change never takes the place of a refused route: one edit from
    /// the hiker's other device can refuse a *Save* under way and the load, in
    /// either order.
    func refuse(_ reason: RouteEditRefusal) {
        guard refusal?.closesTheEditor != true else { return }
        refusal = reason
    }

    func dismissRefusal() {
        refusal = nil
    }

    // MARK: The stretches to check

    /// `nil` for none.
    func focus(onCheck id: Int?) {
        focusedCheckID = id
    }

    /// The answer stands at once. The line is put together again under it, and
    /// each cut goes back to the ground it was placed on: see ``anchors``.
    func choose(_ choice: RouteCheck.Choice, forCheck id: Int) async {
        // Not once a step is made: its distances were measured on the line the
        // old answer drew.
        guard line != nil, !isSaving, !isMakingStep, steps.isEmpty,
              let index = checks.firstIndex(where: { $0.id == id }),
              checks[index].choice != choice,
              choices(of: checks[index]).contains(choice)
        else { return }
        checks[index].choice = choice
        focusedCheckID = id
        await catchUp()
    }

    /// Puts the line together again under ``checks``, after any rebuild under
    /// way and never beside it. Each takes the answers as they stand when it
    /// begins, so the line ends under the last one given.
    private func catchUp() async {
        rebuilds += 1
        let mine = rebuilds
        let previous = rebuilding
        let next = Task { [weak self] in
            await previous?.value
            guard let self else { return }
            await rebuildUnderChecks()
            // Only the newest lets ``settled()`` go.
            if rebuilds == mine { rebuilding = nil }
        }
        rebuilding = next
        await next.value
    }

    /// Waits until the line is drawn under every answer given.
    func settled() async {
        while let pending = rebuilding { await pending.value }
    }

    private func rebuildUnderChecks() async {
        guard let sources, let before = line, var pieces = sources.edit?.assembly else { return }
        pieces.checks = checks
        let wanted = RouteTrimLine.choices(of: pieces.checks)
        guard wanted != before.choices else { return }
        let shown = sourcesRevision
        guard let after = try? await measure(sources, pieces, []), shown == sourcesRevision else { return }
        staleStretches = Self.staleStretches(of: pieces, in: sources)
        line = after
        let start = anchors[.start].map { $0.line.meters(matching: $0.meters, on: after, for: .start) } ?? 0
        let end = anchors[.end].map { $0.line.meters(matching: $0.meters, on: after, for: .end) } ?? after.totalMeters
        startMeters = min(max(start, 0), after.totalMeters)
        endMeters = min(max(end, startMeters), after.totalMeters)
        noteCuts()
        // They were measured along the line the old answer drew.
        junctionMeters = []
        lineRevision += 1
        lookForJunctions()
    }

    /// The recorded time comes from `measured`, the whole line the hike's was
    /// cut from.
    @concurrent
    nonisolated private static func lengths(
        in sources: RouteEditSources,
        measured: RouteTrimLine
    ) async -> (current: Double, choices: [Int: [RouteCheck.Choice: Double]], recorded: TimeInterval) {
        var choices: [Int: [RouteCheck.Choice: Double]] = [:]
        for check in sources.edit?.assembly?.checks ?? [] {
            for choice in sources.choices(of: check) {
                let stretch = RouteAssembly.stretch(of: check, choosing: choice, saved: sources.saved, raw: sources.raw)
                choices[check.id, default: [:]][choice] = stretch.lengthMeters
            }
        }
        let recorded = EditedLine.recordedSeconds(of: measured.applied, cutTo: sources.current)
        return (sources.current.lengthMeters, choices, recorded)
    }

    /// Each stretch whose answer differs from the hike's, as the hike's own
    /// line draws it.
    private static func staleStretches(
        of assembly: RouteAssembly?,
        in sources: RouteEditSources
    ) -> [[CLLocationCoordinate2D]] {
        guard let assembly else { return [] }
        let stored = sources.edit?.assembly?.checks ?? []
        return assembly.checks.compactMap { check in
            guard let before = stored.first(where: { $0.id == check.id }), before.choice != check.choice else {
                return nil
            }
            return RouteAssembly.stretch(of: before, saved: sources.saved, raw: sources.raw).map(\.clCoordinate)
        }
    }

    /// Takes on an edit record that has changed under the visit while its line
    /// has not: the stretches' looks, on the answers given here.
    func adopt(_ looked: RouteEditSources) {
        guard looked.current == sources?.current else { return }
        let stored = looked.edit?.assembly?.checks ?? []
        sources = looked
        isOwedALook = looked.edit?.isOwedALook ?? false
        checks = checks.map { check in
            var merged = check
            if let saved = stored.first(where: { $0.id == check.id }) { merged.isChecked = saved.isChecked }
            return merged
        }
    }

    // MARK: Saving

    /// What a save writes, or `nil` while nothing has changed.
    func editedLine() async -> EditedLine? {
        await settled()
        // A line drawn under other answers than it would be saved with is not
        // kept.
        guard let line, let sources, hasChanges, line.choices == RouteTrimLine.choices(of: checks),
              !isSelectingStretch
        else { return nil }
        var pieces = assembly
        // A save is a look at every stretch.
        for index in (pieces?.checks ?? []).indices { pieces?.checks[index].isChecked = true }
        let cuts = EditedLine.Cuts(range: trim, takingOff: pausesTakenOff)
        return await edit { [pieces, cutWhenLoaded, currentRecordedSeconds] in
            EditedLine(
                line.applied,
                steps: line.steps,
                distances: line.distances,
                cuts: cuts,
                replacing: sources.current,
                recordedBefore: currentRecordedSeconds,
                cutBefore: cutWhenLoaded,
                assembly: pieces
            )
        }
    }

    // MARK: Steps

    /// Draws the line again with `next` made on it. The one place ``steps``
    /// changes after a load.
    ///
    /// - Parameter cuts: where the cuts go: the line's ends, unless a step
    ///   that was a cut is given back as one.
    /// - Parameter isNewStep: whether the last of `next` is being made, and so
    ///   has to change the line to be kept.
    /// - Returns: whether the line was drawn. A load that overtook it, or a
    ///   list that leaves the same line, changes nothing.
    @discardableResult func redraw(
        with next: [RouteStep],
        cuts: EditedLine.Cuts = EditedLine.Cuts(),
        selectingStretch: Bool = false,
        isNewStep: Bool = false
    ) async -> Bool {
        // Before the wait: `next` was worked out on the line shown now.
        let shown = sourcesRevision
        await settled()
        guard let sources, let before = line else { return false }
        var pieces = sources.edit?.assembly
        pieces?.checks = checks
        guard let after = try? await measure(sources, pieces, next), shown == sourcesRevision else { return false }
        if isNewStep, !after.applied.lastStepChangedLine { return false }
        guard after.route != before.route || next.count < steps.count || selectingStretch != isSelectingStretch else {
            return false
        }
        // What the hike's own line, still on the map, has and this one does
        // not is covered. Worked out before anything changes, so nothing is
        // seen half changed.
        let stale = next == (sources.edit?.routeSteps ?? [])
            ? Self.staleStretches(of: pieces, in: sources)
            : await Self.groundLeft(of: sources.current, by: after.route)
        guard shown == sourcesRevision else { return false }
        isSelectingStretch = selectingStretch
        line = after
        startMeters = min(max(cuts.range?.lowerBound ?? 0, 0), after.totalMeters)
        endMeters = min(max(cuts.range?.upperBound ?? after.totalMeters, startMeters), after.totalMeters)
        pausesTakenOff = cuts.takingOff
        anchors = [.start: (after, startMeters), .end: (after, endMeters)]
        noteCuts()
        focusedCheckID = nil
        junctionMeters = []
        staleStretches = stale
        lineRevision += 1
        lookForJunctions()
        return true
    }

    /// Each run of `current`'s legs that `line` has no leg for, between the
    /// same two points and walked or paused alike: a leg taken out as a pause
    /// keeps both its points, and still has to be covered. A line turned round
    /// leaves none.
    @concurrent
    nonisolated private static func groundLeft(
        of current: [RouteCoordinate],
        by line: [RouteCoordinate]
    ) async -> [[CLLocationCoordinate2D]] {
        let kept = Set(line.adjacentPairs().map { Leg($0, $1) })
        var runs: [[CLLocationCoordinate2D]] = []
        // By the index of the point each leg arrives at.
        var run: ClosedRange<Int>?
        func close() {
            guard let open = run else { return }
            runs.append(current[(open.lowerBound - 1)...open.upperBound].map(\.clCoordinate))
            run = nil
        }
        for index in current.indices.dropFirst() {
            if kept.contains(Leg(current[index - 1], current[index])) {
                close()
            } else {
                run = (run?.lowerBound ?? index)...index
            }
        }
        close()
        return runs
    }

    /// Whichever way it is walked, and whether a pause opened it.
    nonisolated private struct Leg: Hashable {
        struct Spot: Hashable, Comparable {
            let latitude: Double
            let longitude: Double

            static func < (one: Self, other: Self) -> Bool {
                (one.latitude, one.longitude) < (other.latitude, other.longitude)
            }
        }

        let ends: [Spot]
        let isPaused: Bool

        init(_ from: RouteCoordinate, _ to: RouteCoordinate) {
            ends = [
                Spot(latitude: from.latitude, longitude: from.longitude),
                Spot(latitude: to.latitude, longitude: to.longitude),
            ].sorted()
            isPaused = to.isPauseBoundary
        }
    }

    /// For handles that are picking a stretch out.
    func select(_ stretch: ClosedRange<Double>) {
        guard isSelectingStretch, let line else { return }
        startMeters = min(max(stretch.lowerBound, 0), line.totalMeters)
        endMeters = min(max(stretch.upperBound, startMeters), line.totalMeters)
        anchors = [.start: (line, startMeters), .end: (line, endMeters)]
        noteCuts()
    }

    /// Puts both handles back on the line's ends. Not by ``move(_:to:)``, which
    /// leaves a handle that stands there already the pause it takes off.
    func clearCuts() {
        guard let line else { return }
        startMeters = 0
        endMeters = line.totalMeters
        pausesTakenOff = []
        anchors = [.start: (line, startMeters), .end: (line, endMeters)]
        noteCuts()
    }

    /// On the map, or `nil` with no line.
    func spot(of handle: RouteTrimHandle) -> RouteTrimLine.Spot? {
        guard let line else { return nil }
        // A stretch keeps a pause at either edge on its side: see
        // `RouteStep.swift`.
        let takesOffPause = isSelectingStretch || pausesTakenOff.contains(handle.endPause)
        return line.spot(of: handle, at: position(of: handle), takingOffPause: takesOffPause)
    }

    /// Where the kept line ends: the cut, or the line's own end while the
    /// handles cut nothing.
    func keptSpot(of handle: RouteTrimHandle) -> RouteTrimLine.Spot? {
        guard isSelectingStretch, let line else { return spot(of: handle) }
        return line.spot(of: handle, at: handle == .start ? 0 : line.totalMeters)
    }

    /// `nil` where the line has no clock.
    func timestamp(of handle: RouteTrimHandle) -> Date? {
        line?.timestamp(
            of: handle,
            at: position(of: handle),
            takingOffPause: pausesTakenOff.contains(handle.endPause)
        )
    }
}

/// The trim the map draws, if a screen has one up. A reference type, so the
/// map observes it and no view re-renders for a handle that moved.
@Observable
final class RouteTrimPreview {
    private(set) var session: RouteTrimSession?

    /// For ``RouteTrimSession/show(on:)`` alone.
    func present(_ session: RouteTrimSession) {
        guard self.session !== session else { return }
        self.session = session
    }

    /// For ``RouteTrimSession/end()`` alone.
    func withdraw(_ session: RouteTrimSession) {
        guard self.session === session else { return }
        self.session = nil
    }
}
