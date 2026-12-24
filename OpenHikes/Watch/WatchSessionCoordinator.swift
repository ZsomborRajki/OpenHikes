//
//  WatchSessionCoordinator.swift
//  OpenHikes
//
//  The phone's half of the watch link, and the only place this target touches
//  WatchConnectivity.
//
//  Which door each payload takes:
//
//  - The library goes as the application context, where the latest wins, with
//    the watch's switches and the sent hikes.
//  - Trails and receipts go by `transferUserInfo`, never `sendMessage`: the
//    system queues a transfer across relaunches.
//  - The phone's own recording goes by `sendMessage`, and is dropped out of
//    reach: a late reading is a wrong one.
//
//  `transferUserInfo` on a session that has not activated is a programmer
//  error, and a switch to another paired watch takes an activated session down
//  again. A trail or a receipt can finish in either window, so each goes
//  through ``WatchSessionActivation``; the library waits in
//  ``WatchLibraryPublication``.
//
//  Each delegate callback arrives on a background queue and decodes to a
//  `Sendable` value before it hops.
//

import Foundation
import OpenHikesShared
import os
import SwiftData
#if canImport(WatchConnectivity)
import WatchConnectivity
#endif

/// `WCSession`'s reply handler, carried to the main actor. The handler is not
/// `Sendable`, and boxing it is safe because `WCSession` lets it be called from
/// any queue and every path here calls it exactly once.
///
/// `nonisolated` on the struct is load-bearing: the box would otherwise be
/// main-actor isolated and unable to leave.
nonisolated struct ReplyBox: @unchecked Sendable {
    private let handler: ([String: Any]) -> Void

    init(_ handler: @escaping ([String: Any]) -> Void) {
        self.handler = handler
    }

    func send(_ message: [String: Any]) { handler(message) }
}

@MainActor
@Observable
final class WatchSessionCoordinator: NSObject {
    nonisolated private static let logger = Logger(subsystem: "OpenHikes", category: "WatchLink")

    /// Whether a watch is paired and has OpenHikes on it. Never on an iPad or a
    /// Mac, whose session is unsupported.
    private(set) var isWatchAppInstalled = false
    /// Whether a hike's screen offers *Send to Apple Watch*. Not on the
    /// in-memory fallback, from which a send would push a real hike off the
    /// list for one that is gone when the app quits.
    var offersSending: Bool { isWatchAppInstalled && storageIsDurable }
    /// The hikes sent to the watch, by id, for a hike's screen. Kept apart from
    /// ``sentHikes``, which also changes when a trail reaches the session, so
    /// that such a change draws nothing.
    private(set) var sentHikeIDs: Set<UUID>
    @ObservationIgnored private var sentHikes: WatchSentHikes

    @ObservationIgnored private let container: ModelContainer
    /// The phone's recording, as the watch sees and drives it. Made by
    /// ``register(_:)``, because the intent coordinator is built after this
    /// object.
    @ObservationIgnored private var mirror: WatchRecordingMirror?
    /// What a fresh reading of the library is taken through. Weak: it is
    /// registered with `AppDependencyManager`, and this object must not keep it
    /// alive.
    @ObservationIgnored private weak var intents: HikeIntentCoordinator?

    /// Walks whose import is in flight, by session. The import's ledger
    /// recognizes a repeat only once the first is saved, and two arrivals land
    /// as two tasks that would both fetch before either inserted.
    @ObservationIgnored private var importsInFlight: Set<UUID> = []
    /// `nil` for a launch with no Health store to write to.
    @ObservationIgnored private let healthExport: WatchWalkHealthExport?
    @ObservationIgnored private let defaults: UserDefaults
    /// The trail graph a package's junctions are read from, or `nil` for a
    /// launch with none.
    @ObservationIgnored private let trailGraph: (any TrailGraphProviding)?
    /// Tells of a switch turned on this phone, or arriving from iCloud, without
    /// waiting for the library to change.
    @ObservationIgnored private let preferenceObservation = PreferenceObservation()
    /// False for a launch on the in-memory fallback, which takes no walk from the
    /// watch, sends again none of the trails it keeps and takes none off it: see
    /// ``keep(_:)``, ``answer(_:)`` and ``removeFromWatch(_:)``.
    @ObservationIgnored private let storageIsDurable: Bool
    /// How many reads of each sent trail are under way, which the watch asking
    /// for one leaves alone. Counted, because a hiker can send one again while
    /// the first read runs.
    @ObservationIgnored private var sentTrailsReading: [UUID: Int] = [:]

    #if canImport(WatchConnectivity)
    @ObservationIgnored private var session: WCSession?
    /// The library, what the watch was last sent of it and whether it still has
    /// to go.
    @ObservationIgnored private var library = WatchLibraryPublication()
    @ObservationIgnored private var activation = WatchSessionActivation()
    /// The copies of sent trails this phone cancelled itself, whose failure
    /// owes nothing.
    @ObservationIgnored private var cancellations = WatchSentTrailCancellations()
    /// When this launch read the list of hikes sent, until its first activation
    /// has sent again what an earlier launch still owed. `nil` after that, and
    /// on a launch whose storage is not durable.
    @ObservationIgnored private var owedTrailsSentBefore: Date?
    #endif

    init(
        container: ModelContainer,
        defaults: UserDefaults,
        healthExport: WatchWalkHealthExport? = nil,
        trailGraph: (any TrailGraphProviding)? = nil,
        storageIsDurable: Bool = true
    ) {
        self.container = container
        self.healthExport = healthExport
        self.defaults = defaults
        self.trailGraph = trailGraph
        self.storageIsDurable = storageIsDurable
        let stored = WatchSentHikes.stored(in: defaults)
        sentHikes = stored
        sentHikeIDs = Set(stored.entries.map(\.hike.id))
        #if canImport(WatchConnectivity)
        owedTrailsSentBefore = storageIsDurable ? .now : nil
        #endif
        super.init()
        #if canImport(WatchConnectivity)
        preferenceObservation.observe(defaults: defaults) { [weak self] in
            self?.switchesMayHaveChanged()
        }
        #endif
    }

    /// The library as the watch is sent it.
    ///
    /// The switches and the sent hikes are read when the library is written
    /// rather than when `catalog` was swept, so a library leaving after a send
    /// lists it: the order ``WatchSentTrailShelf/keeps(_:sentAt:under:)``
    /// relies on.
    static func digest(of catalog: SharedHikeCatalog, defaults: UserDefaults) -> WatchLibraryDigest {
        let switches = WatchLibraryPublication.Switches(defaults)
        return WatchLibraryDigest(
            hikes: Array(catalog.hikes.prefix(WatchLibraryDigest.hikeBudget)),
            autoPauseEnabled: switches.autoPause,
            junctionWarningsEnabled: switches.junctionWarnings,
            sentHikes: WatchSentHikes.stored(in: defaults).rows(in: catalog)
        )
    }

    /// Hands over the seam a watch's buttons reach the recorder through. Until
    /// it is called, as in a hosted suite, the watch can fetch trails and send
    /// walks but neither see nor drive a recording.
    func register(_ coordinator: HikeIntentCoordinator) {
        intents = coordinator
        mirror = WatchRecordingMirror(coordinator: coordinator) { [weak self] recording in
            self?.send(recording)
        }
    }

    func activate() {
        #if canImport(WatchConnectivity)
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        self.session = session
        session.delegate = self
        session.activate()
        #endif
    }

    /// Publishes the library to whatever watch is paired. Silent on failure:
    /// what failed stays pending, for ``flushLibrary()``.
    func publish(_ catalog: SharedHikeCatalog) {
        #if canImport(WatchConnectivity)
        library.offer(catalog)
        flushLibrary()
        #endif
    }

    // MARK: Answering the watch

    private func sendTrail(_ request: WatchTrailRequest) {
        // The graph only while the warnings are on: finding junctions can mean
        // downloading it, and a watch that taps at no fork must not wait on
        // that. Turning the switch on sends the library, which has the watch
        // ask again.
        Task { [container, trailGraph = isJunctionWarningsOn ? trailGraph : nil] in
            // A hike deleted since the watch's list was published. The next
            // library takes its row off.
            guard let package = await WatchTrailPackaging.answer(to: request, from: container, graph: trailGraph)
            else { return }
            send(package)
        }
    }

    /// Imports a walk from the watch and, once it is saved, sends the receipt
    /// that lets the watch delete it. Answers whether it took the walk.
    ///
    /// Not on the in-memory fallback: the walk would be gone when the app
    /// quits, and the receipt would have the watch delete the only copy.
    @discardableResult func keep(_ walk: WatchRecordedWalk) -> Bool {
        guard storageIsDurable else {
            Self.logger.error("A walk from the watch arrived on the in-memory store; no receipt, so the watch keeps it")
            return false
        }
        guard importsInFlight.insert(walk.sessionID).inserted else {
            Self.logger.debug("A walk from the watch arrived while the same one was still being saved")
            return false
        }
        // Owed to Health from the save that keeps it, because the process can
        // end between the receipt below and the export: see *Owed until it
        // lands* in `HikeWorkoutExport.swift`.
        let owingHealth = healthExport?.isAsked == true
        Task { [container] in
            let outcome = await WatchWalkImport.store(walk, in: container, owingHealth: owingHealth)
            importsInFlight.remove(walk.sessionID)
            guard outcome.deservesReceipt else {
                Self.logger.error(
                    "A walk from the watch was refused; no receipt sent, so the watch keeps it"
                )
                return
            }
            send(WatchWalkReceipt(sessionID: walk.sessionID))
            // The library the watch holds lacks the new hike.
            await republishLibrary()
            // Last, because the first write asks for Health permission, and
            // nothing should wait behind that prompt.
            await healthExport?.export(walk, after: outcome)
        }
        return true
    }

    /// Republishes the library after this coordinator changed it. A fresh
    /// sweep, because the App Group's file is the library as the last sweep
    /// read it, before the walk that just arrived.
    private func republishLibrary() async {
        guard let coordinator = intents else { return }
        // Detached: the sweep encodes the library and writes a file, and a
        // `nonisolated async` call made from here would run on the main actor.
        await Task.detached(priority: .utility) { [weak self] in
            await SharedHikeCatalogPublisher.publishCatalog(from: coordinator, watch: self)
        }.value
    }

    /// Sends the library again when a switch is not what the watch was last
    /// sent.
    private func switchesMayHaveChanged() {
        #if canImport(WatchConnectivity)
        guard library.switchesMayHaveChanged(defaults: defaults) else { return }
        flushLibrary()
        #endif
    }

    /// Sets the library as the session's context, if it still has to go. One
    /// the session refuses stays pending, for the next activation, the watch
    /// coming to the front, or the next change of a switch or of the library.
    private func flushLibrary() {
        #if canImport(WatchConnectivity)
        guard let session, session.activationState == .activated else { return }
        do {
            try library.flush(defaults: defaults) { digest in
                try session.updateApplicationContext(WatchLink.message(digest))
            }
        } catch {
            Self.logger.debug(
                "The watch library could not be published: \(error.localizedDescription, privacy: .public)"
            )
        }
        #endif
    }

    private func send(_ package: WatchTrailPackage) {
        #if canImport(WatchConnectivity)
        guard allowsTransfers else {
            activation.hold(package)
            return
        }
        transfer { try WatchLink.message(package) }
        #endif
    }

    private func send(_ receipt: WatchWalkReceipt) {
        #if canImport(WatchConnectivity)
        guard allowsTransfers else {
            activation.hold(receipt)
            return
        }
        transfer { try WatchLink.message(receipt) }
        #endif
    }

    /// Performs a command and replies with what happened. An empty reply on any
    /// failure, never none: the watch's button stays disabled until an answer
    /// arrives.
    private func answer(_ command: WatchRecordingCommand, through reply: ReplyBox) {
        guard let mirror else {
            reply.send([:])
            return
        }
        Task {
            let outcome = await mirror.perform(command)
            do {
                reply.send(try WatchLink.message(outcome))
            } catch {
                Self.logger.error(
                    "A command outcome could not be encoded: \(error.localizedDescription, privacy: .public)"
                )
                reply.send([:])
            }
        }
    }

    /// Pushes a recording reading to the watch, or drops it when the watch is
    /// not reachable: see this file's header.
    private func send(_ recording: WatchPhoneRecording) {
        #if canImport(WatchConnectivity)
        guard let session, session.isReachable else { return }
        do {
            // `@Sendable`, or it is main-actor isolated and traps when
            // WatchConnectivity calls it on its own queue (*Concurrency* in
            // `AGENTS.md`).
            session.sendMessage(try WatchLink.message(recording), replyHandler: nil) { @Sendable error in
                Self.logger.debug(
                    "A recording reading did not reach the watch: \(error.localizedDescription, privacy: .public)"
                )
            }
        } catch {
            Self.logger.error(
                "A recording reading could not be encoded: \(error.localizedDescription, privacy: .public)"
            )
        }
        #endif
    }

    /// Hands the session a transfer, once ``allowsTransfers`` has said it may
    /// go. Encoding fails only on a non-finite `Double`.
    ///
    /// - Returns: whether the session took the message.
    @discardableResult private func transfer(_ build: () throws -> [String: Any]) -> Bool {
        #if canImport(WatchConnectivity)
        guard let session else { return false }
        do {
            session.transferUserInfo(try build())
            return true
        } catch {
            Self.logger.error(
                "A message to the watch could not be encoded: \(error.localizedDescription, privacy: .public)"
            )
            return false
        }
        #else
        return false
        #endif
    }

    #if canImport(WatchConnectivity)
    /// Whether `transferUserInfo` may be called now, by what the delegate last
    /// reported and by the session's own state.
    private var allowsTransfers: Bool {
        guard let session else { return false }
        return activation.allowsTransfers(sessionActivated: session.activationState == .activated)
    }

    /// The session answered `activate()`, at launch or at the end of a switch.
    private func activationFinished(activated: Bool) {
        guard let release = activation.finished(activated: activated) else { return }
        for package in release.packages { send(package) }
        for package in release.sentTrails { send(sent: package) }
        for receipt in release.receipts { send(receipt) }
        sendOwedTrails()
    }
    #endif
}

// MARK: - Sending a trail to keep

/// In the class's own file, so it reaches the class's private state, and an
/// extension so that the class's body stays the length the lint holds it to.
extension WatchSessionCoordinator {
    /// Sends `hike`'s trail to the watch to keep: *Send to Apple Watch*.
    ///
    /// Written down first, so that every library from here on lists it, then
    /// the library, then the trail, which the list owes until the session has
    /// taken it.
    func sendToWatch(_ hike: SharedHikeSummary) {
        sentHikes.send(hike, at: .now)
        sentHikes.store(in: defaults)
        sentHikesChanged()
        sendKept(hike.id)
    }

    /// Takes `hikeID` off the watch: the next library leaves it out, and a copy
    /// of its trail still queued is cancelled.
    ///
    /// Not on the in-memory fallback: the list is of saved hikes, and a recording
    /// recovered a second time there has the id of the one it was saved as.
    func removeFromWatch(_ hikeID: UUID) {
        guard storageIsDurable, sentHikes.remove(hikeID) else { return }
        sentHikes.store(in: defaults)
        sentHikesChanged()
        #if canImport(WatchConnectivity)
        cancelQueuedSentTrails(of: hikeID, readBefore: .distantFuture)
        #endif
    }

    private func sentHikesChanged() {
        sentHikeIDs = Set(sentHikes.entries.map(\.hike.id))
        #if canImport(WatchConnectivity)
        library.sentHikesChanged()
        flushLibrary()
        #endif
    }

    /// The session has taken `package`, which it queues from here across
    /// relaunches: the list no longer owes it.
    private func trailHandedOver(_ package: WatchTrailPackage) {
        guard sentHikes.handedOver(package.hikeID, readAt: package.sentAt, at: .now) else { return }
        sentHikes.store(in: defaults)
    }

    /// Reads `hikeID`'s trail and sends it to the watch to keep. A hike that is
    /// gone owes the watch nothing more; a read that failed stays owed.
    private func sendKept(_ hikeID: UUID) {
        sentTrailsReading[hikeID, default: 0] += 1
        Task { [container, trailGraph = isJunctionWarningsOn ? trailGraph : nil] in
            let read = await WatchTrailPackaging.sentTrail(of: hikeID, from: container, graph: trailGraph)
            let reading = (sentTrailsReading[hikeID] ?? 1) - 1
            sentTrailsReading[hikeID] = reading > 0 ? reading : nil
            switch read {
            case .package(let package):
                send(sent: package)
            case .gone:
                if sentHikes.dropDebt(hikeID) { sentHikes.store(in: defaults) }
            case .unavailable:
                break
            }
        }
    }

    /// The watch lacks trails its library lists as sent: sends again each one
    /// that is not on its way already. Nothing from a launch whose storage is
    /// not durable, whose store holds none of them.
    func answer(_ request: WatchSentTrailRequest) {
        guard storageIsDurable else { return }
        let queued = queuedSentTrails
        let asked = request.hikeIDs.filter { hikeID in
            sentHikes.answersRequest(
                for: hikeID,
                askedUnder: request.librarySentAt,
                onItsWay: sentTrailsReading[hikeID] != nil || queued.contains(hikeID)
            )
        }
        guard !asked.isEmpty else { return }
        for hikeID in asked { sentHikes.owe(hikeID) }
        sentHikes.store(in: defaults)
        for hikeID in asked { sendKept(hikeID) }
    }

    /// The hikes with a copy of their sent trail still in the session's queue.
    private var queuedSentTrails: Set<UUID> {
        #if canImport(WatchConnectivity)
        Set((session?.outstandingUserInfoTransfers ?? []).compactMap { transfer in
            WatchLink.sentTrailStamp(in: transfer.userInfo)?.hikeID
        })
        #else
        []
        #endif
    }

    private var isJunctionWarningsOn: Bool {
        defaults.isOn(.junctionWarnings)
    }

    private func send(sent package: WatchTrailPackage) {
        #if canImport(WatchConnectivity)
        // Taken off while it was read or held.
        guard sentHikes.contains(package.hikeID) else { return }
        guard allowsTransfers else {
            activation.hold(sent: package)
            return
        }
        guard cancelQueuedSentTrails(of: package.hikeID, readBefore: package.sentAt),
              transfer({ try WatchLink.message(sentTrail: package) })
        else { return }
        trailHandedOver(package)
        #endif
    }

    #if canImport(WatchConnectivity)
    /// Cancels the copies of `hikeID`'s trail still queued that were read no
    /// later than `readAt`. A sent trail is tens of kilobytes, and a hiker
    /// sending one again out of range would otherwise queue one a press.
    ///
    /// - Returns: false when a copy read later is still queued, which the one
    ///   read at `readAt` must not overtake.
    @discardableResult private func cancelQueuedSentTrails(of hikeID: UUID, readBefore readAt: Date) -> Bool {
        let queued = (session?.outstandingUserInfoTransfers ?? []).filter { transfer in
            WatchLink.sentTrailStamp(in: transfer.userInfo)?.hikeID == hikeID
        }
        let isLaterQueued = queued.contains { transfer in
            WatchLink.sentTrailStamp(in: transfer.userInfo).map { $0.readAt > readAt } ?? false
        }
        guard !isLaterQueued else { return false }
        for transfer in queued {
            if let stamp = WatchLink.sentTrailStamp(in: transfer.userInfo) { cancellations.cancelled(stamp) }
            transfer.cancel()
        }
        return true
    }

    /// The session gave up on the copy stamped `stamp`. Unless this phone
    /// cancelled it, the trail is owed again.
    func sentTrailTransferFailed(_ stamp: WatchSentTrailStamp) {
        guard cancellations.failureOwesTrail(stamp), sentHikes.owe(stamp.hikeID) else { return }
        sentHikes.store(in: defaults)
    }

    /// Sends again, once a launch, every trail an earlier launch sent and never
    /// handed to the session. Read again now, so the watch keeps the route as
    /// it stands.
    private func sendOwedTrails() {
        guard let launchedAt = owedTrailsSentBefore else { return }
        owedTrailsSentBefore = nil
        for hikeID in sentHikes.trailsOwed(sentBefore: launchedAt) {
            sendKept(hikeID)
        }
    }
    #endif
}

#if canImport(WatchConnectivity)
nonisolated extension WatchSessionCoordinator: WCSessionDelegate {
    func session(
        _ session: WCSession,
        activationDidCompleteWith state: WCSessionActivationState,
        error: Error?
    ) {
        if let error {
            Self.logger.error("Watch session activation failed: \(error.localizedDescription, privacy: .public)")
        }
        let activated = state == .activated
        let installed = session.isWatchAppInstalled
        let reachable = session.isReachable
        onMainActor { [weak self] in
            guard let self else { return }
            isWatchAppInstalled = installed
            // The first moment any of these can work. The mirror is otherwise
            // started only by a change of reachability, which a watch app
            // already in the foreground when this process launched never
            // produces.
            flushLibrary()
            activationFinished(activated: activated)
            mirror?.reachabilityChanged(to: reachable)
        }
    }

    func sessionDidBecomeInactive(_ session: WCSession) {
        // A switch to another watch has begun: what finishes before the next
        // activation waits for it.
        onMainActor { [weak self] in self?.activation.becameInactive() }
    }

    /// Required on iOS, where a session can be handed to a different watch.
    /// Reactivated, or that watch stays empty.
    func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
    }

    func sessionWatchStateDidChange(_ session: WCSession) {
        let installed = session.isWatchAppInstalled
        onMainActor { [weak self] in self?.isWatchAppInstalled = installed }
    }

    /// On iOS, reachable means the watch app is in the foreground.
    func sessionReachabilityDidChange(_ session: WCSession) {
        let reachable = session.isReachable
        onMainActor { [weak self] in
            self?.mirror?.reachabilityChanged(to: reachable)
            // The watch's list is being looked at, and its own request for one
            // can be lost. A library the session refused goes first, for a
            // launch with no coordinator to sweep it again.
            guard reachable else { return }
            self?.flushLibrary()
            Task { await self?.republishLibrary() }
        }
    }

    /// A message that expects an answer, which is only ever a command. A
    /// command has no transfer fallback: delivered late, a Stop ends a hike ten
    /// minutes after the hiker gave up on it.
    func session(
        _ session: WCSession,
        didReceiveMessage message: [String: Any],
        replyHandler: @escaping ([String: Any]) -> Void
    ) {
        guard WatchLink.kind(of: message) == .recordingCommand else {
            deliver(message)
            replyHandler([:])
            return
        }
        let reply = ReplyBox(replyHandler)
        do {
            let command = try WatchLink.recordingCommand(from: message)
            onMainActor { [weak self] in
                guard let self else {
                    reply.send([:])
                    return
                }
                answer(command, through: reply)
            }
        } catch {
            Self.logger.error(
                """
                A command from the watch was refused: \
                \(error.localizedDescription, privacy: .public)
                """
            )
            reply.send([:])
        }
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        deliver(message)
    }

    /// A transfer the phone queued has finished, delivered or not. Only a sent
    /// trail that failed matters here.
    func session(_ session: WCSession, didFinish userInfoTransfer: WCSessionUserInfoTransfer, error: Error?) {
        guard let error, let stamp = WatchLink.sentTrailStamp(in: userInfoTransfer.userInfo) else { return }
        Self.logger.debug("A sent trail did not reach the watch: \(error.localizedDescription, privacy: .public)")
        onMainActor { [weak self] in self?.sentTrailTransferFailed(stamp) }
    }

    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        deliver(userInfo)
    }

    /// A walk, in the file the watch kept it in. Read before this returns,
    /// because the system deletes the file then.
    func session(_ session: WCSession, didReceive file: WCSessionFile) {
        do {
            deliver(try WatchLink.message(fromFileAt: file.fileURL, metadata: file.metadata ?? [:]))
        } catch {
            Self.logger.error(
                "A file from the watch could not be read: \(error.localizedDescription, privacy: .public)"
            )
        }
    }

    /// Decodes on the delivering queue and hands a `Sendable` value across.
    private func deliver(_ message: [String: Any]) {
        guard let kind = WatchLink.kind(of: message) else {
            Self.logger.debug("A message from the watch carried no kind this build knows")
            return
        }
        do {
            switch kind {
            case .trailRequest:
                let request = try WatchLink.trailRequest(from: message)
                onMainActor { [weak self] in self?.sendTrail(request) }
            case .libraryRequest:
                // Answered with a sweep, for the reason ``republishLibrary()``
                // gives.
                onMainActor { [weak self] in
                    Task { await self?.republishLibrary() }
                }
            case .recordedWalk:
                // From a file, or from the user info an earlier watch build
                // sends.
                let walk = try WatchLink.recordedWalk(from: message)
                onMainActor { [weak self] in self?.keep(walk) }
            case .recordingCommand:
                // Only the door with a reply handler takes a command:
                // performing one here would leave the watch with no answer.
                Self.logger.debug("A recordingCommand arrived without a reply handler and was ignored")
            case .sentTrailRequest:
                let request = try WatchLink.sentTrailRequest(from: message)
                onMainActor { [weak self] in self?.answer(request) }
            case .commandOutcome, .libraryDigest, .phoneRecording, .sentTrail, .trailPackage, .walkReceipt:
                // The phone's own outgoing kinds.
                Self.logger.debug(
                    "Ignoring \(kind.rawValue, privacy: .public), which the phone sends rather than receives"
                )
            }
        } catch {
            Self.logger.error(
                """
                A \(kind.rawValue, privacy: .public) message was refused: \
                \(error.localizedDescription, privacy: .public)
                """
            )
        }
    }
}
#endif
