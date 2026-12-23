//
//  RouteEditChecksTests+OtherDevice.swift
//  OpenHikesTests
//
//  *Edit Route* while an edit from the hiker's other device lands. The screen
//  is keyed on the line and the edit record and reloads when either moves, but
//  that reload can land after a tap and before what it asked for is worked out.
//
//  A look taken from the hike as it stands by then would mark checks nobody on
//  this screen has seen, so *Looks Good* is refused, and the checks stay owed.
//  An answer or a step worked out on the line before is dropped, and Save is
//  refused, or the line before would be written over the other device's. Held
//  while the store is still bringing that line in: `RouteTrimDestinationTests`.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

extension RouteEditChecksTests {
    /// What waits for an answer to be drawn before it is made.
    enum WaitingStep: String, CaseIterable, Sendable {
        /// Which keeps the cut as a step first.
        case pickingOutAStretch = "picking out a stretch"
        case straightening = "straightening the stretch"
    }

    /// The other device cuts the end off the hike and saves it, while the
    /// screen here still shows the line before.
    ///
    /// - Returns: What the screen's reload then reads.
    private func cutElsewhere(_ hike: Hike, in context: ModelContext) async -> RouteEditSources {
        let other = await visit(hike, in: context)
        other.move(.end, to: Self.savedDistances[8])
        #expect(await other.save(to: destination(for: hike, in: context)), "precondition")
        #expect(hike.route == Self.cutLine, "precondition")
        return await RouteEditSources.reading(hike, drawn: hike.route, in: context.container)
    }

    private static let cutLine = Array(saved[0...8])

    // MARK: A reload that lands first

    @Test("an answer drawn while the other device's edit is loading is dropped, and the screen can still save")
    func answerOvertakenByAReloadIsDropped() async throws {
        let context = try Fixture.modelContext()
        let hike = try recording(in: context)
        let session = await visit(hike, in: context)
        let arrived = await cutElsewhere(hike, in: context)
        let held = HeldRouteTrimWork()
        session.measure = held.measure

        let loading = Task { await session.load(arrived) }
        await settleDelegateHop(until: "the new line is measured") { held.heldCount == 1 }
        let answering = Task { await session.choose(.gps, forCheck: Line.checkID) }
        await settleDelegateHop(until: "the answer's line is measured too") { held.heldCount == 2 }
        held.letOneGo()
        await loading.value
        held.letOneGo()
        await answering.value

        #expect(session.line?.route == Self.saved)
        #expect(session.checks.first?.choice == .matched)
        #expect(session.endMeters == Self.savedDistances[8])
        #expect(!session.hasChanges)
        session.move(.end, to: Self.savedDistances[6])
        #expect(await session.save(to: destination(for: hike, in: context)))
        #expect(hike.route == Array(Self.saved[0...6]))
    }

    @Test("a step that waits for an answer is not made on a line that came meanwhile", arguments: WaitingStep.allCases)
    func waitingStepOvertakenByAReloadIsDropped(_ step: WaitingStep) async throws {
        let context = try Fixture.modelContext()
        let hike = try recording(in: context)
        let session = await visit(hike, in: context)
        let arrived = await cutElsewhere(hike, in: context)
        switch step {
        case .pickingOutAStretch: session.move(.end, to: Self.savedDistances[6])
        case .straightening: await session.beginStretch()
        }
        let held = HeldRouteTrimWork()
        session.measure = held.measure
        let answering = Task { await session.choose(.gps, forCheck: Line.checkID) }
        await settleDelegateHop(until: "the answer's line is held") { held.heldCount == 1 }
        session.measure = RouteTrimLine.measuring(_:under:steps:)

        let making = Task {
            switch step {
            case .pickingOutAStretch: await session.beginStretch()
            case .straightening: await session.straightenStretch()
            }
        }
        await settleDelegateHop(until: "the step waits for the answer") { session.isMakingStep }
        await session.load(arrived)
        held.letOneGo()
        await answering.value
        await making.value

        #expect(session.steps.isEmpty)
        #expect(!session.isSelectingStretch)
        #expect(session.line?.route == Self.saved)
        #expect(!session.hasChanges)
    }

    @Test("Save is refused when the other device's edit lands while the line is cut, and that edit stays")
    func saveOvertakenByAReloadIsRefused() async throws {
        let context = try Fixture.modelContext()
        let hike = try recording(in: context)
        let session = await visit(hike, in: context)
        session.move(.start, to: Self.savedDistances[2])
        let arrived = await cutElsewhere(hike, in: context)
        let held = HeldRouteTrimWork()
        session.edit = held.edit

        let target = destination(for: hike, in: context)
        let saving = Task { await session.save(to: target) }
        await settleDelegateHop(until: "the line is cut") { held.heldCount == 1 }
        await session.load(arrived)
        held.letOneGo()

        #expect(await !saving.value)
        #expect(session.refusal == .lineChanged)
        #expect(hike.route == Self.cutLine, "the other device's edit is not written over")
        #expect(hike.routeEdit == arrived.edit)
    }

    @Test("Save says so when the other device's edit lands while it waits for an answer")
    func saveWaitingForAnAnswerIsRefused() async throws {
        let context = try Fixture.modelContext()
        let hike = try recording(in: context)
        let session = await visit(hike, in: context)
        let arrived = await cutElsewhere(hike, in: context)
        let held = HeldRouteTrimWork()
        session.measure = held.measure
        let answering = Task { await session.choose(.gps, forCheck: Line.checkID) }
        await settleDelegateHop(until: "the answer's line is held") { held.heldCount == 1 }
        session.measure = RouteTrimLine.measuring(_:under:steps:)

        let target = destination(for: hike, in: context)
        let saving = Task { await session.save(to: target) }
        await settleDelegateHop(until: "the save waits for the answer") { session.isSaving }
        await session.load(arrived)
        held.letOneGo()
        await answering.value

        #expect(await !saving.value)
        #expect(session.refusal == .lineChanged)
        #expect(hike.route == Self.cutLine)
    }

    /// The reload clears what was to be saved, so without the tap's own
    /// revision there would be nothing to save and nothing said.
    @Test("Save tapped before the other device's edit reloads is refused once it has")
    func saveTappedBeforeAReloadIsRefused() async throws {
        let context = try Fixture.modelContext()
        let hike = try recording(in: context)
        let session = await visit(hike, in: context)
        session.move(.start, to: Self.savedDistances[2])
        let tapped = session.sourcesRevision
        await session.load(cutElsewhere(hike, in: context))

        #expect(await !session.save(to: destination(for: hike, in: context), tappedOn: tapped))

        #expect(session.refusal == .lineChanged)
        #expect(hike.route == Self.cutLine)
    }

    /// The hike's line stops short of the stretch, so the answer the other
    /// device gives for it changes the record and not the line.
    @Test("Save keeps an answer the other device gave for a stretch the trim cuts off", arguments: [false, true])
    func saveOverAnAnswerOutsideTheTrimIsRefused(reloadsWhileSettling: Bool) async throws {
        let context = try Fixture.modelContext()
        let hike = try recording(in: context)
        let first = await visit(hike, in: context)
        first.move(.end, to: Self.savedDistances[2])
        #expect(await first.save(to: destination(for: hike, in: context)), "precondition")
        let short = hike.route
        let session = await visit(hike, in: context)
        session.move(.end, to: Self.savedDistances[8])
        let other = await visit(hike, in: context)
        await other.choose(.gps, forCheck: Line.checkID)
        #expect(await other.save(to: destination(for: hike, in: context)), "precondition")
        #expect(hike.route == short, "precondition: the line is as it was")
        let arrived = await RouteEditSources.reading(hike, drawn: hike.route, in: context.container)

        var target = destination(for: hike, in: context)
        if reloadsWhileSettling { target.settle = { await session.load(arrived) } }

        #expect(await !session.save(to: target))
        #expect(session.refusal == .lineChanged)
        #expect(hike.route == short)
        #expect(hike.routeEdit?.assembly?.checks.first?.choice == .gps)
    }

    // MARK: Looks Good

    @Test("Looks Good on a line replaced from the other device is refused, and the hike still asks")
    func lookAtAReplacedLineIsRefused() async throws {
        let context = try Fixture.modelContext()
        let hike = try recording(in: context)
        let session = await visit(hike, in: context)

        // iCloud brings the other device's line before this screen reloads.
        hike.replaceRoute(with: Self.saved.map { point in
            RouteCoordinate(
                latitude: point.latitude,
                longitude: point.longitude + Line.traceOffset,
                timestamp: point.timestamp
            )
        })
        try context.save()

        #expect(await !look(session, at: hike, in: context))
        #expect(session.refusal == .lineChanged)
        #expect(hike.routeEdit?.isOwedALook == true)
        #expect(session.isOwedALook)
    }

    /// The same line, and a record that now also asks about a drive off the
    /// end: a look the hiker gave the record they saw is not a look at this.
    @Test("Looks Good on a review record changed from the other device is refused")
    func lookAtAChangedRecordIsRefused() async throws {
        let context = try Fixture.modelContext()
        let hike = try recording(in: context)
        let session = await visit(hike, in: context)

        hike.routeEdit = RouteEdit(assembly: Self.assembly, notOnFoot: RouteEdit.NotOnFoot(Self.carriedEnds))
        try context.save()

        #expect(await !look(session, at: hike, in: context))
        #expect(session.refusal == .lineChanged)
        let edit = try #require(hike.routeEdit)
        #expect(edit.isOwedALook)
        #expect(edit.uncheckedNotOnFoot != nil, "the drive off the end is still asked about")
        #expect(edit.uncheckedCount == 1, "and so is the stretch")
    }

    /// The tap is on what the screen showed. A reload already queued when
    /// the hiker tapped lands before the look runs, and the checks it brings
    /// are not the ones looked at.
    @Test("Looks Good tapped before the other device's record reloads is refused once it has")
    func lookOvertakenByAReloadIsRefused() async throws {
        let context = try Fixture.modelContext()
        let hike = try recording(in: context)
        let session = await visit(hike, in: context)
        let tapped = session.sourcesRevision
        hike.routeEdit = RouteEdit(assembly: Self.assembly, notOnFoot: RouteEdit.NotOnFoot(Self.carriedEnds))
        try context.save()

        await session.load(RouteEditSources.reading(hike, drawn: hike.route, in: context.container))

        #expect(await !look(session, at: hike, in: context, tappedOn: tapped))
        #expect(session.refusal == .lineChanged)
        #expect(hike.routeEdit?.uncheckedNotOnFoot != nil, "the drive off the end is still asked about")
        #expect(session.isOwedALook, "and the screen, now showing it, still asks")
    }

    /// Once the screen has reloaded on the new record, what it shows is what
    /// is looked at.
    @Test("after the screen reloads on the other device's record, Looks Good takes it")
    func lookAfterReloadIsTaken() async throws {
        let context = try Fixture.modelContext()
        let hike = try recording(in: context)
        let session = await visit(hike, in: context)
        hike.routeEdit = RouteEdit(assembly: Self.assembly, notOnFoot: RouteEdit.NotOnFoot(Self.carriedEnds))
        try context.save()

        await session.load(RouteEditSources.reading(hike, drawn: hike.route, in: context.container))

        #expect(await look(session, at: hike, in: context))
        #expect(hike.routeEdit?.isOwedALook == false)
    }

    /// A record keeps a figure that is not a number rather than refusing to
    /// be written — see ``RouteEdit/encoder()`` — and such a record is never
    /// equal to itself, so the look is held to its bytes.
    @Test("Looks Good takes a record holding a figure that is not a number")
    func lookAtARecordWithANonFiniteFigure() async throws {
        let context = try Fixture.modelContext()
        let hike = try recording(in: context)
        hike.originalRoute = Self.saved
        var edit = try #require(hike.routeEdit)
        edit.original = RouteEdit.Original(distanceMeters: .nan, date: hike.date, recordedWalk: nil, notOnFoot: nil)
        hike.routeEdit = edit
        try context.save()
        let session = await visit(hike, in: context)
        #expect(session.isOwedALook, "precondition: the record opens, and asks")

        #expect(await look(session, at: hike, in: context))
        #expect(session.refusal == nil)
        #expect(hike.routeEdit?.isOwedALook == false)
        #expect(hike.routeEdit?.original?.distanceMeters.isNaN == true, "and the figure is kept as it was")
    }
}
