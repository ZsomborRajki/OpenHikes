//
//  RecordingEntry.swift
//  OpenHikes
//
//  The record button on the map: whether a recording is live, and what a tap
//  on it does. The recording screen's own Start (``RecordingStartButton``) and
//  the Home Screen's *Record a Hike* go through here too.
//
//  A tap starts the recorder, and asks for the screen as a widget's link does
//  (``HikeOpenRequests``), because the map cannot reach the sheet's navigation
//  stack. Start asks too, though its screen is up: that selects the recording
//  it began.
//
//  A hiker walks a trail or records one, never both, so a walk under way is
//  asked about first (``walkToEnd``). One who left the trail and chose *Record
//  Instead* has already answered (``recordInsteadOfWalk()``).
//

import Foundation
import OpenHikesShared

@MainActor
@Observable
final class RecordingEntry {
    private let isLive: @MainActor () -> Bool
    private let start: @MainActor (RecordingSeed?) async -> Void
    private let walkUnderWay: @MainActor () -> String?
    private let takeUpOwedWalk: @MainActor () -> Void
    private let endWalk: @MainActor () -> Bool
    private let takeOverWalk: @MainActor () async -> WalkHandOff
    private let unclaimedSeed: @MainActor () -> RecordingSeed?
    private let settleRecovery: @MainActor () async -> Void
    private let hasFailureToShow: @MainActor () -> Bool
    private let refusesStart: @MainActor () -> Bool
    private let walkIdentity: @MainActor () -> WalkIdentity?
    private let isOffTrailAsked: @MainActor () -> Bool
    private let openRequests: HikeOpenRequests

    /// Whether the store refused the End ``endWalkAndRecord()`` asked for,
    /// which ``MapScreenAlerts`` says. ``recordInsteadOfWalk()`` has its
    /// question asked again instead.
    var walkEndRefused = false

    /// The walk the hiker is being asked about, where no button had asked: see
    /// ``SwiftUICore/View/quickActionWalkAlert(_:from:model:)``.
    var walkAskedAbout: AskedWalk?

    struct AskedWalk: Equatable {
        let trail: String
        let walk: WalkIdentity?
    }

    /// Closures, so that the map's suites need no recorder, store or journal.
    ///
    /// - Parameters:
    ///   - isLive: read inside the map's observation, as `walkUnderWay` is, so
    ///     both have to read observable state.
    ///   - walkUnderWay: the title of the trail being walked.
    ///   - takeUpOwedWalk: has a walk this launch could not read read again.
    ///     Apart from `walkUnderWay`, which bodies read, because it can take a
    ///     walk up.
    ///   - endWalk: answers `false` when the store refused, which leaves the
    ///     walk under way.
    init(
        isLive: @escaping @MainActor () -> Bool,
        start: @escaping @MainActor (RecordingSeed?) async -> Void,
        walkUnderWay: @escaping @MainActor () -> String? = { nil },
        takeUpOwedWalk: @escaping @MainActor () -> Void = { /* nothing owed */ },
        endWalk: @escaping @MainActor () -> Bool = { true },
        takeOverWalk: @escaping @MainActor () async -> WalkHandOff = { .noWalk },
        unclaimedSeed: @escaping @MainActor () -> RecordingSeed? = { nil },
        settleRecovery: @escaping @MainActor () async -> Void = { /* nothing to recover */ },
        hasFailureToShow: @escaping @MainActor () -> Bool = { false },
        refusesStart: @escaping @MainActor () -> Bool = { false },
        walkIdentity: @escaping @MainActor () -> WalkIdentity? = { nil },
        isOffTrailAsked: @escaping @MainActor () -> Bool = { false },
        openRequests: HikeOpenRequests
    ) {
        self.isLive = isLive
        self.start = start
        self.walkUnderWay = walkUnderWay
        self.takeUpOwedWalk = takeUpOwedWalk
        self.endWalk = endWalk
        self.takeOverWalk = takeOverWalk
        self.unclaimedSeed = unclaimedSeed
        self.settleRecovery = settleRecovery
        self.hasFailureToShow = hasFailureToShow
        self.refusesStart = refusesStart
        self.walkIdentity = walkIdentity
        self.isOffTrailAsked = isOffTrailAsked
        self.openRequests = openRequests
    }

    convenience init(recorder: HikeRecorder, walkSession: TrailWalkSession, openRequests: HikeOpenRequests) {
        self.init(
            isLive: { [weak recorder] in recorder?.isActive == true },
            start: { [weak recorder] seed in await recorder?.start(carrying: seed) },
            walkUnderWay: { [weak walkSession] in walkSession?.walkUnderWayTitle },
            takeUpOwedWalk: { [weak walkSession] in walkSession?.settleOwedLaunchRestore() },
            endWalk: { [weak walkSession] in
                guard let walkSession else { return true }
                let end = walkSession.end()
                // Felt as the detail's End is — see `WalkHaptics.swift`.
                end.hapticMoment.play()
                if case .refused = end { return false }
                return true
            },
            takeOverWalk: { [weak walkSession] in
                guard let walkSession else { return .noWalk }
                let handOff = await walkSession.handOffToRecording()
                handOff.hapticMoment?.play()
                return handOff
            },
            unclaimedSeed: { [weak recorder] in recorder?.unclaimedSeed },
            settleRecovery: { [weak recorder] in await recorder?.settleAutomaticRecovery() },
            hasFailureToShow: { [weak recorder] in recorder?.hasStorageFailureToShow == true },
            refusesStart: { [weak recorder] in recorder?.refusesStartOverKeptWalk() == true },
            walkIdentity: { [weak walkSession] in walkSession?.walkIdentity },
            isOffTrailAsked: { [weak walkSession] in walkSession?.offTrailQuestion != nil },
            openRequests: openRequests
        )
    }

    var isRecording: Bool { isLive() }

    /// The trail whose walk has to end before a recording starts, which the
    /// buttons ask about. `nil` beside a live recording, which is only opened.
    var walkToEnd: String? { isLive() ? nil : walkUnderWay() }

    /// Opens the recording under way, or starts one. The buttons ask about a
    /// walk before this is reached, but only about one that was read, so it is
    /// asked about here too.
    ///
    /// - Parameter fromRecordingScreen: whether this is the recording screen's
    ///   own Start, which tries a failed handoff again, because that screen
    ///   explained the failure: see ``HikeRecorder/unclaimedSeed``.
    func requestRecording(fromRecordingScreen: Bool = false) {
        Task {
            takeUpOwedWalk()
            await askOrRecord(fromRecordingScreen: fromRecordingScreen)
        }
    }

    /// Runs in one turn from the look at the walk to the recorder's claim, so
    /// that no fix takes a walk up in between.
    private func askOrRecord(fromRecordingScreen: Bool = false) async {
        if let trail = walkToEnd {
            walkAskedAbout = AskedWalk(trail: trail, walk: walkIdentity())
            return
        }
        await record(carrying: fromRecordingScreen ? unclaimedSeed() : nil)
    }

    /// Asks for the screen after a refused start too, because the refusal is
    /// explained there: see ``HikeRecorder/hasScreenToShow``.
    private func record(carrying seed: RecordingSeed?) async {
        if !isLive() { await start(seed) }
        openRequests.openRecording()
    }

    /// The Home Screen's *Record a Hike*. It can be what launched the app, so
    /// the launch's recovery is waited for: until it ends it reads as a live
    /// recording, and a hiker with none would be shown one that never began.
    ///
    /// A walk is not asked about while another question waits, because SwiftUI
    /// holds a second alert back until the first is answered. The walk's own
    /// question offers the same, and carries over what the walk covered.
    func requestFromHomeScreen(underAlert isAlertUp: Bool = false) {
        Task {
            await settleRecovery()
            guard !hasFailureToShow(), !refusesStart() else {
                openRequests.openRecording()
                return
            }
            takeUpOwedWalk()
            guard walkToEnd == nil || !(isAlertUp || isOffTrailAsked()) else { return }
            await askOrRecord()
        }
    }

    /// The hiker said yes to ending `asked`. Another walk can have replaced it
    /// while the alert was up, and nobody was asked about that one.
    func endAskedWalkAndRecord(_ asked: AskedWalk) {
        guard walkToEnd == nil || walkIdentity() == asked.walk else { return }
        endWalkAndRecord()
    }

    /// The hiker said yes to ending their walk to record. One the store would
    /// not end stays under way, and nothing starts beside it.
    func endWalkAndRecord() {
        if walkToEnd != nil {
            guard !refusesStart() else {
                openRequests.openRecording()
                return
            }
            guard endWalk() else {
                walkEndRefused = true
                return
            }
        }
        requestRecording()
    }

    /// *Record Instead*, off the trail: ends the walk where it was last on its
    /// trail, and records on from what it covered. ``WalkHandOff`` has what
    /// else can come of it.
    ///
    /// With a recording in the way, such as an interrupted one that cannot be
    /// read or a finished one still to be saved, that one's screen is opened
    /// and the walk goes on: ended first, it would have none to go into.
    func recordInsteadOfWalk() {
        Task {
            await settleRecovery()
            guard !isLive(), !refusesStart() else {
                openRequests.openRecording()
                return
            }
            let seed: RecordingSeed?
            switch await takeOverWalk() {
            case let .ended(_, carried): seed = carried
            case .noWalk: seed = nil
            case .refused, .overtaken: return
            }
            await record(carrying: seed)
        }
    }
}

extension HikeRecorder {
    /// Whether the recording screen has something to show: a recording under
    /// way, or a failure. A start that was refused leaves no session, so a link
    /// that went by ``isActive`` alone would open nothing, and this screen is
    /// the one place that says why.
    var hasScreenToShow: Bool {
        if case .failed = phase { return true }
        return isActive
    }

    /// Whether a start failed on what is stored, and nobody has dismissed the
    /// failure. Another start would let go of the walk a handoff left for the
    /// retry (``unclaimedSeed``). A refusal of location does not count: the
    /// hiker may have lifted it in Settings, and a start asks again.
    var hasStorageFailureToShow: Bool {
        guard !isActive, case let .failed(failure) = phase else { return false }
        return switch failure {
        case .locationDenied, .preciseLocationRequired: false
        case .lastRecordingUnsaved, .save, .storage, .storageUnavailable, .tooShort: true
        }
    }
}
