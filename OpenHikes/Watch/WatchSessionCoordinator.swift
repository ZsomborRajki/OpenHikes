//
//  WatchSessionCoordinator.swift
//  OpenHikes
//
//  The phone's half of the watch link, and the only place this target touches
//  WatchConnectivity.
//
//  ## What it does
//
//  These, and deliberately no more:
//
//  * Publishes the hiker's library as the session's *application context*, so
//    a watch that wakes up out of range still has a list of trails. Latest
//    wins, which is what a list of trails is. The Auto-Pause switch rides on
//    it, because the watch's own recordings follow it — see
//    ``WatchLibraryDigest/autoPauseEnabled`` — and so does the junction
//    warnings switch, which the watch's taps follow.
//  * Answers a ``WatchTrailRequest`` with the trail's geometry and its
//    junctions, unless the watch already holds that revision of it.
//  * Sends a hike's trail to the watch unasked when the hiker presses *Send
//    to Apple Watch* on its screen, for the watch to keep, and lists it on the
//    library as sent until the hiker takes it off, later sends push it out or
//    it is deleted — see ``WatchSentHikes`` (#1992). By `transferUserInfo`,
//    as an answer goes, because it is sent before a trip, to land on a watch
//    that may be asleep or out of reach, and must outlast the app closing.
//    Until the session has taken the trail the list owes it, and a launch
//    sends again what an earlier one still owed.
//  * Takes a ``WatchRecordedWalk`` and keeps it, then sends a receipt so the
//    watch can let go of it — and writes it to Health, through
//    ``WatchWalkHealthExport``, because the watch threw its own workout away.
//  * Mirrors *this phone's* recording to the watch and performs the buttons
//    the watch sends back, both through ``WatchRecordingMirror``.
//
//  ## What it deliberately does not do
//
//  The last of those is the phone→watch direction, and it is the only
//  direction in which a recording is shared. A watch recording is never
//  mirrored here: it is the watch's from the first fix to the last, and the
//  phone learns about it as a finished track. ``WatchRecordedWalk``'s header
//  argues why, and ``WatchPhoneRecording``'s argues why the reverse is safe —
//  the short of it is that going this way there is still exactly one
//  authority, `HikeRecorder`, and the watch is a fourth surface on it rather
//  than a fourth answer beside it.
//
//  Nothing here reaches that recorder directly. Every read and every command
//  goes through `HikeIntentCoordinator`, which is what the Control Center
//  toggle and every Siri phrase already go through.
//
//  It also holds no `ModelContext`. Everything it writes goes through
//  ``WatchWalkImport``, off the main actor, against a context built and
//  discarded inside one call — the shape the repository instructions require
//  of anything touching the store from a delegate.
//
//  ## Nothing transfers unless the session has activated
//
//  `transferUserInfo` on a session that has not activated is a programmer
//  error, and on iOS a session that has activated can stop being one: when
//  the hiker switches to another paired watch it becomes inactive, then
//  deactivated, until it is activated again. A package or a receipt is the
//  end of an asynchronous job and can finish in either window, so each goes
//  through ``WatchSessionActivation``, which holds it and lets it go on the
//  next activation that succeeds. The library waits the same way, in
//  ``WatchLibraryPublication``, which also keeps it waiting when the session
//  refuses the context, until one is taken. The watch keeps the same rule on
//  its side, in `WatchLinkActivation`.
//
//  ## Isolation
//
//  Every `WCSessionDelegate` callback is `nonisolated` and arrives on a
//  background queue. Each decodes to a `Sendable` value before hopping, which
//  is what keeps a `[String: Any]` — not `Sendable` — from crossing an
//  isolation boundary.
//
//  A handler passed to `sendMessage` arrives on that queue too, and is
//  `@Sendable` for it. A closure written in this main-actor class is
//  otherwise main-actor isolated, and because WatchConnectivity's handler
//  types say nothing about isolation, Swift checks it at run time and traps
//  when the framework calls it from its own queue. 1.7 (1) crashed at launch
//  that way, the first time a reading failed to reach the watch.
//

import Foundation
import OpenHikesShared
import os
import SwiftData
#if canImport(WatchConnectivity)
import WatchConnectivity
#endif

/// `WCSession`'s reply handler, carried to the main actor.
///
/// The handler is `([String: Any]) -> Void` and `[String: Any]` is not
/// `Sendable`, so the closure is not either and cannot cross an isolation
/// boundary on its own — while the work that produces the answer is the
/// recorder's and is main-actor by definition. This is the same box
/// `SystemHikeActivityPresenter` puts an `Activity` in for the same reason,
/// and it is safe on the same grounds: `WCSession` documents the handler as
/// callable from any queue, and every path through ``WatchSessionCoordinator``
/// calls it exactly once.
///
/// `nonisolated` on the struct is load-bearing, not decoration:
/// `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor` would otherwise make the box
/// itself main-actor isolated and unable to leave.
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

    /// Whether a watch is paired and has OpenHikes on it. Never on an iPad
    /// or a Mac, whose session is unsupported and never activates.
    private(set) var isWatchAppInstalled = false
    /// Whether a hike's screen offers *Send to Apple Watch*: a watch has
    /// OpenHikes on it, and this launch's store is durable. A send from the
    /// in-memory fallback would push a real hike off the list for one that
    /// is gone when the app quits.
    var offersSending: Bool { isWatchAppInstalled && storageIsDurable }
    /// The hikes sent to the watch, by id. Read by a hike's screen, which
    /// offers to take its hike off. Only which hikes, so a trail reaching the
    /// session, which changes ``sentHikes`` and not this, draws nothing.
    private(set) var sentHikeIDs: Set<UUID>
    /// The hikes sent to the watch, as ``SettingsKey/watchSentHikes`` keeps
    /// them, with whether each trail is still owed to the session.
    @ObservationIgnored private var sentHikes: WatchSentHikes

    @ObservationIgnored private let container: ModelContainer
    /// The phone's recording, as the watch sees and drives it. Built lazily
    /// because it needs the intent coordinator, which is registered after
    /// this object exists — see ``register(_:)``.
    @ObservationIgnored private var mirror: WatchRecordingMirror?
    /// The seam a fresh reading of the library is taken through, kept for
    /// ``republishLibrary()``. Weak for the reason ``WatchRecordingMirror``
    /// holds it weakly: it is registered with `AppDependencyManager` and this
    /// object must not be what keeps it alive.
    @ObservationIgnored private weak var intents: HikeIntentCoordinator?

    /// Walks whose import is in flight, by the session they came from.
    ///
    /// ``WatchWalkImport``'s ledger recognises a repeat that arrives *after*
    /// the first was saved; this is what recognises one that arrives while it
    /// is still being saved. `transferUserInfo` can deliver the same walk
    /// twice — a lost receipt is the ordinary cause — and two arrivals land as
    /// two tasks that would both fetch before either inserted.
    @ObservationIgnored private var importsInFlight: Set<UUID> = []
    /// The Health writer for a walk that arrives, or `nil` for a launch with
    /// no Health store to write to — the same `nil` the recorder's writer is.
    @ObservationIgnored private let healthExport: WatchWalkHealthExport?
    /// Where the Auto-Pause and junction warnings switches are read, for the
    /// library the watch is sent.
    @ObservationIgnored private let defaults: UserDefaults
    /// The trail graph a package's junctions are read from, or `nil` for a
    /// launch with none, whose packages carry no junctions.
    @ObservationIgnored private let trailGraph: (any TrailGraphProviding)?
    /// Holds the suite's change notification, so a switch turned on this
    /// phone, or arriving from iCloud, reaches the watch without waiting for
    /// the library to change.
    @ObservationIgnored private let preferenceObservation = PreferenceObservation()
    /// False for a launch on the in-memory fallback, whose store holds no
    /// hikes. It sends the watch no library, which would list none and take
    /// every trail sent off the watch, and sends no trail again for a send it
    /// cannot read (``WatchLibraryPublication``).
    @ObservationIgnored private let storageIsDurable: Bool
    /// How many reads of each sent trail are under way, which the watch
    /// asking for one leaves alone: it is on its way. Counted, because a
    /// hiker can send one again while the first read runs.
    @ObservationIgnored private var sentTrailsReading: [UUID: Int] = [:]

    #if canImport(WatchConnectivity)
    @ObservationIgnored private var session: WCSession?
    /// The library, what the watch was last sent of it and whether it still
    /// has to go.
    ///
    /// `updateApplicationContext` is refused until activation has completed,
    /// and the one sweep that publishes runs from `OpenHikesApp.init` — before
    /// `activate()` has even been called, let alone finished. Without holding
    /// it the watch's list would miss the launch that produced it, and there
    /// is no second sweep behind it. A context the session refuses waits the
    /// same way.
    @ObservationIgnored private var library: WatchLibraryPublication
    /// Whether the session can take a transfer, and the packages and receipts
    /// that finished while it could not. See ``WatchSessionActivation``.
    @ObservationIgnored private var activation = WatchSessionActivation()
    /// The copies of sent trails this phone cancelled itself, which the
    /// session reporting as failed owes nothing — see
    /// ``WatchSentTrailCancellations``.
    @ObservationIgnored private var cancellations = WatchSentTrailCancellations()
    /// When this launch read the list of hikes sent, until its first
    /// activation has sent again every trail sent before then that is still
    /// owed — see ``WatchSentHikes/trailsOwed(sentBefore:)``. `nil` after,
    /// and from the start of a launch whose storage is not durable.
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
        library = WatchLibraryPublication(storageIsDurable: storageIsDurable)
        owedTrailsSentBefore = storageIsDurable ? .now : nil
        #endif
        super.init()
        #if canImport(WatchConnectivity)
        preferenceObservation.observe(defaults: defaults) { [weak self] in
            self?.switchesMayHaveChanged()
        }
        #endif
    }

    /// The library as the watch is sent it: the newest trails, the
    /// Auto-Pause and junction warnings switches as `defaults` holds them,
    /// and the hikes sent to the watch, as `defaults` lists them now and
    /// `catalog` names them.
    ///
    /// Read when the library is written rather than when `catalog` was
    /// swept, so a library leaving after a send lists it: the order
    /// ``WatchSentTrailShelf/keeps(_:sentAt:under:)`` relies on.
    static func digest(of catalog: SharedHikeCatalog, defaults: UserDefaults) -> WatchLibraryDigest {
        let autoPause = defaults.object(forKey: SettingsKey.autoPauseEnabled) as? Bool
        let junctionWarnings = defaults.object(forKey: SettingsKey.junctionWarningsEnabled) as? Bool
        return WatchLibraryDigest(
            hikes: Array(catalog.hikes.prefix(WatchLibraryDigest.hikeBudget)),
            autoPauseEnabled: autoPause ?? SettingsDefault.autoPauseEnabled,
            junctionWarningsEnabled: junctionWarnings ?? SettingsDefault.junctionWarningsEnabled,
            sentHikes: WatchSentHikes.stored(in: defaults).rows(in: catalog)
        )
    }

    /// Hands over the seam a watch's buttons reach the recorder through.
    ///
    /// Separate from `init` because the two are built at different moments:
    /// this object is the model's and the coordinator is assembled in
    /// `OpenHikesApp.init` from the model's own recorder. Until this is
    /// called the watch can still fetch trails and send walks; what it cannot
    /// do is see or drive a recording, which is the correct behaviour for a
    /// launch that has not registered one — a hosted test bundle's, for
    /// instance.
    func register(_ coordinator: HikeIntentCoordinator) {
        intents = coordinator
        mirror = WatchRecordingMirror(coordinator: coordinator) { [weak self] recording in
            self?.send(recording)
        }
    }

    /// Starts the session, if this device can have one.
    func activate() {
        #if canImport(WatchConnectivity)
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        self.session = session
        session.delegate = self
        session.activate()
        #endif
    }

    /// Publishes the library to whatever watch is paired.
    ///
    /// The *application context* rather than a transfer, because there is one
    /// current answer and the ones in between are worthless — the same
    /// argument `SharedStore.saveHikeCatalog` makes for replacing the App
    /// Group's copy wholesale rather than writing per change.
    ///
    /// Silent on failure, like the catalogue sweep it rides beside: nothing a
    /// hiker does depends on this having worked this second. What failed is
    /// kept and sent again — see ``flushLibrary()``.
    func publish(_ catalog: SharedHikeCatalog) {
        #if canImport(WatchConnectivity)
        library.offer(catalog)
        flushLibrary()
        #endif
    }

    // MARK: Answering the watch

    private func sendTrail(_ request: WatchTrailRequest) {
        // The graph only while the warnings are on. Finding junctions can
        // mean downloading it, and a watch that taps at no fork must not wait
        // on that for its trail. Turning the switch on sends the library,
        // which has the watch ask for its trail again, junctions and all.
        Task { [container, trailGraph = isJunctionWarningsOn ? trailGraph : nil] in
            // Nothing to send is nothing to report either. A hike deleted
            // since the watch's list was published leaves the watch drawing
            // its waiting state, and the next digest takes the row off its
            // list.
            guard let package = await WatchTrailPackaging.answer(to: request, from: container, graph: trailGraph)
            else { return }
            send(package)
        }
    }

    /// Imports a walk from the watch and, once it is saved, sends the receipt
    /// that lets the watch delete it. Answers whether it took the walk.
    ///
    /// Not on a launch whose store is the in-memory fallback: the walk would
    /// be saved where it is gone when the app quits, and the receipt would
    /// have the watch delete the only copy. Refused, the watch keeps it and
    /// offers it again at the next launch.
    @discardableResult func keep(_ walk: WatchRecordedWalk) -> Bool {
        guard storageIsDurable else {
            Self.logger.error("A walk from the watch arrived on the in-memory store; no receipt, so the watch keeps it")
            return false
        }
        guard importsInFlight.insert(walk.sessionID).inserted else {
            Self.logger.debug("A walk from the watch arrived while the same one was still being saved")
            return false
        }
        // Owed to Health from the save that keeps it, because the receipt and
        // the republish below come before the export and the process can end
        // between them — see *Owed until it lands* in `HikeWorkoutExport.swift`.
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
            // The library the watch holds now names a trail it does not have.
            // Republishing is what closes that, and is cheap: it is a list of
            // at most fifty rows replacing a list of at most fifty rows.
            await republishLibrary()
            // Last, because it is the one step that can wait on a person: the
            // first write asks for Health permission, and neither the receipt
            // nor the watch's list should be held behind that prompt.
            await healthExport?.export(walk, after: outcome)
        }
        return true
    }

    /// Republishes the catalogue after this coordinator changed the library.
    ///
    /// A fresh *sweep* rather than a re-read of the App Group's copy, which is
    /// the difference between this working and this being a no-op:
    /// `SharedHikeCatalogPublisher` has exactly one caller, at launch, so
    /// the file on disk is by construction the library as it stood *before*
    /// the walk that just arrived. Sending it again would send the same list
    /// without the new hike in it, and the watch would not see the walk it
    /// had recorded until the phone was launched again.
    ///
    /// Still one reading feeding both consumers, which is the property that
    /// argument was really about: the sweep writes the App Group's copy and
    /// hands the watch the same list, so the widget's picker and the watch
    /// cannot disagree.
    ///
    /// Silent when nothing has registered an intent coordinator — a launch
    /// that cannot read the library is one where nothing was saved either.
    private func republishLibrary() async {
        guard let coordinator = intents else { return }
        // Detached for the reason the publisher's own entry point is: the
        // sweep encodes the library and writes the App Group's file, and a
        // `nonisolated async` call made from here would run on *this* actor
        // under approachable concurrency — which is the main one.
        await Task.detached(priority: .utility) { [weak self] in
            await SharedHikeCatalogPublisher.publishCatalog(from: coordinator, watch: self)
        }.value
    }

    /// Sends the library again when the Auto-Pause or junction warnings
    /// switch is not what the watch was last sent.
    private func switchesMayHaveChanged() {
        #if canImport(WatchConnectivity)
        guard library.switchesMayHaveChanged(defaults: defaults) else { return }
        flushLibrary()
        #endif
    }

    /// The library to send the watch again, because the Auto-Pause switch in
    /// `defaults` is no longer `sentAutoPause`, or the junction warnings
    /// switch no longer `sentJunctionWarnings`, or `nil`. Nothing before the
    /// first library has gone, because that one carries both switches, and
    /// nothing when another key of the suite changed.
    static func catalogToResend(
        _ latest: SharedHikeCatalog?,
        sentAutoPause: Bool?, // swiftlint:disable:this discouraged_optional_boolean
        sentJunctionWarnings: Bool?, // swiftlint:disable:this discouraged_optional_boolean
        defaults: UserDefaults
    ) -> SharedHikeCatalog? {
        guard let latest, let sentAutoPause else { return nil }
        let digest = digest(of: latest, defaults: defaults)
        let junctionsMoved = sentJunctionWarnings.map { digest.junctionWarningsEnabled != $0 } ?? false
        guard digest.autoPauseEnabled != sentAutoPause || junctionsMoved else { return nil }
        return latest
    }

    /// Sets the library as the session's context, if it still has to go
    /// and the session can take one.
    ///
    /// Silent when nothing is pending, and harmless when the session is not
    /// activated or refuses the context: the library stays pending, with the
    /// switches the watch was last sent unchanged, for the next activation,
    /// the watch coming to the front, or the next change of a switch or of
    /// the library — whichever comes first, and with the switches as they
    /// stand then.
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

    /// Performs a command and replies with what happened.
    ///
    /// An empty reply on any failure rather than none at all: the watch has
    /// disabled the button it pressed until an answer arrives, and a reply
    /// handler that is never called leaves it that way until the system times
    /// it out.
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

    /// Pushes a recording reading to the watch.
    ///
    /// `sendMessage` rather than a transfer, and dropped outright when the
    /// watch is not reachable. This is the one payload here that is *only*
    /// meaningful now: a reading queued while the watch app was closed would
    /// arrive describing a recording that has since moved on, and the watch
    /// has nothing to draw it on anyway. The mirror only runs while the watch
    /// is reachable for the same reason.
    private func send(_ recording: WatchPhoneRecording) {
        #if canImport(WatchConnectivity)
        guard let session, session.isReachable else { return }
        do {
            // `@Sendable` keeps this handler off the main actor; see the
            // file header's Isolation.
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

    /// `transferUserInfo` for everything the phone sends back or sends to
    /// keep, once ``allowsTransfers`` has said it may go.
    ///
    /// Queued to the system's own container and retried across relaunches,
    /// which all of these need: a package is tens of kilobytes, a trail sent
    /// before a trip has to land while the watch is asleep or out of reach,
    /// and a receipt that never arrives leaves the watch holding a walk
    /// forever.
    ///
    /// Encoding fails only on a non-finite `Double` — a route carrying a `nan`
    /// latitude — which is worth a log and is not worth a crash.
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
    /// Whether `transferUserInfo` may be called now: ``WatchSessionActivation``
    /// decides, from what the delegate last reported and the session's own
    /// state, which a switch moves before its callback reaches this actor.
    private var allowsTransfers: Bool {
        guard let session else { return false }
        return activation.allowsTransfers(sessionActivated: session.activationState == .activated)
    }

    /// The session answered `activate()`, at launch or at the end of a
    /// switch, which is the first moment a held package or receipt can go.
    /// A failure lets nothing go and keeps what is held for the next answer.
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
    /// Sends `hike`'s trail to the watch to keep, and lists it there as sent
    /// — *Send to Apple Watch*, from the hike's screen.
    ///
    /// Written down first, so that every library from here on lists it,
    /// then the library, then the trail: read and packaged off the main
    /// actor as an answer is, and sent under its own kind, so the watch keeps
    /// it rather than taking it for the trail a screen is waiting on. Sent
    /// again, it goes to the top of the list and the watch keeps the newer
    /// read.
    ///
    /// The entry owes the watch its trail until the session has taken a read
    /// made since, so a phone closed while the trail is read sends it at its
    /// next launch — see ``WatchSentHikes``.
    func sendToWatch(_ hike: SharedHikeSummary) {
        sentHikes.send(hike, at: .now)
        sentHikes.store(in: defaults)
        sentHikesChanged()
        sendKept(hike.id)
    }

    /// Takes `hikeID` off the watch: the next library leaves it out, and the
    /// watch lets its trail go — *Remove from Apple Watch*, and a hike
    /// deleted on this phone. A copy of it still queued is cancelled.
    func removeFromWatch(_ hikeID: UUID) {
        guard sentHikes.remove(hikeID) else { return }
        sentHikes.store(in: defaults)
        sentHikesChanged()
        #if canImport(WatchConnectivity)
        cancelQueuedSentTrails(of: hikeID, readBefore: .distantFuture)
        #endif
    }

    /// Sends the library again, with the list as it now stands.
    private func sentHikesChanged() {
        sentHikeIDs = Set(sentHikes.entries.map(\.hike.id))
        #if canImport(WatchConnectivity)
        library.sentHikesChanged()
        flushLibrary()
        #endif
    }

    /// The session has taken `package`, a trail sent to keep, which it queues
    /// from here across relaunches: the list no longer owes it.
    private func trailHandedOver(_ package: WatchTrailPackage) {
        guard sentHikes.handedOver(package.hikeID, readAt: package.sentAt, at: .now) else { return }
        sentHikes.store(in: defaults)
    }

    /// Reads `hikeID`'s trail and sends it to the watch to keep, under its
    /// own kind — see ``WatchMessageKind/sentTrail``. A hike that is gone
    /// owes the watch nothing more; a read that failed stays owed.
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

    /// The watch lacks trails its library lists as sent: sends again each
    /// one that is not on its way already, being read or in the session's
    /// queue — see ``WatchSentHikes/answersRequest(for:askedUnder:onItsWay:)``.
    /// Owed until the session takes it, as a send is. Nothing from a launch
    /// whose storage is not durable, whose store holds none of them.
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

    /// The hikes with a copy of their sent trail still in the session's
    /// queue, on its way to the watch.
    private var queuedSentTrails: Set<UUID> {
        #if canImport(WatchConnectivity)
        Set((session?.outstandingUserInfoTransfers ?? []).compactMap { transfer in
            WatchLink.sentTrailStamp(in: transfer.userInfo)?.hikeID
        })
        #else
        []
        #endif
    }

    /// Whether the junction warnings switch is on, as the watch is sent it.
    private var isJunctionWarningsOn: Bool {
        defaults.object(forKey: SettingsKey.junctionWarningsEnabled) as? Bool
            ?? SettingsDefault.junctionWarningsEnabled
    }

    private func send(sent package: WatchTrailPackage) {
        #if canImport(WatchConnectivity)
        // Taken off while it was read or held: nothing to send.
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
    /// Cancels the copies of `hikeID`'s trail still queued that were read
    /// no later than `readAt`, which a later read or the hike's removal makes
    /// worthless: a sent trail is tens of kilobytes, and a hiker sending one
    /// again out of range would otherwise queue one a press.
    ///
    /// - Returns: false when a copy read later is still queued, which the
    ///   one read at `readAt` must not overtake.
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
    /// cancelled it, the trail is owed again: the next launch sends it, and
    /// so does the watch asking for it.
    func sentTrailTransferFailed(_ stamp: WatchSentTrailStamp) {
        guard cancellations.failureOwesTrail(stamp), sentHikes.owe(stamp.hikeID) else { return }
        sentHikes.store(in: defaults)
    }

    /// Sends again, once a launch, every trail an earlier launch sent and
    /// never handed to the session: it was closed while the trail was read,
    /// or before the session could take it, and the list is all that
    /// remembers the send. Read again now, so the watch keeps the route as
    /// it stands. What this launch sent itself is on its way already.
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
/// `nonisolated` on the extension rather than on the members, which is the
/// spelling the repository instructions require under
/// `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`.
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
            // This is the first moment any of the next three can work.
            // `publish(_:)` was called from `OpenHikesApp.init` before
            // `activate()` was, so it had nothing to send through; a package
            // or a receipt that finished during a switch was held; and the
            // mirror is otherwise started only by a *change* of reachability,
            // which a watch app already in the foreground when this process
            // launched never produces.
            flushLibrary()
            activationFinished(activated: activated)
            mirror?.reachabilityChanged(to: reachable)
        }
    }

    /// Required on iOS, where a session can be handed to a different watch.
    ///
    /// Reactivated rather than left dormant: the paired watch is a new device
    /// with none of this hiker's trails on it, and a session nobody
    /// reactivated is a watch that stays empty forever.
    func sessionDidBecomeInactive(_ session: WCSession) {
        // The session takes no new transfer from here until the switch has
        // activated it again. A package or a receipt that finishes in between
        // waits for that answer rather than reaching a session that refuses
        // it — see ``WatchSessionActivation``.
        onMainActor { [weak self] in self?.activation.becameInactive() }
    }

    func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
    }

    func sessionWatchStateDidChange(_ session: WCSession) {
        let installed = session.isWatchAppInstalled
        onMainActor { [weak self] in self?.isWatchAppInstalled = installed }
    }

    /// On iOS this says the watch app is in the *foreground*, which is exactly
    /// the window in which mirroring a recording is worth anything.
    func sessionReachabilityDidChange(_ session: WCSession) {
        let reachable = session.isReachable
        onMainActor { [weak self] in
            self?.mirror?.reachabilityChanged(to: reachable)
            // Belt and braces beside the watch's own request: a watch app
            // coming to the front is the one moment its list is certainly
            // being looked at, and a context costs nothing to set again. It
            // also covers the watch's request being lost, which a transfer
            // can be if the app is killed between sending and delivery. A
            // library the session refused goes first, as it stands, for a
            // launch with no coordinator to sweep it again.
            guard reachable else { return }
            self?.flushLibrary()
            Task { await self?.republishLibrary() }
        }
    }

    /// A message that expects an answer, which is only ever a command.
    ///
    /// Commands take this door and nothing else — no transfer fallback. A
    /// *fact* delivered late is still a fact; a **button** delivered late is a
    /// hike that starts ten minutes after the hiker gave up and put their
    /// watch down. When the phone is out of range the watch says so and
    /// disables the buttons, which is the honest answer.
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

    /// A transfer the phone queued has finished, delivered or not. Only a
    /// sent trail that failed is worth anything here — see
    /// ``WatchSessionCoordinator/sentTrailTransferFailed(_:)``.
    func session(_ session: WCSession, didFinish userInfoTransfer: WCSessionUserInfoTransfer, error: Error?) {
        guard let error, let stamp = WatchLink.sentTrailStamp(in: userInfoTransfer.userInfo) else { return }
        Self.logger.debug("A sent trail did not reach the watch: \(error.localizedDescription, privacy: .public)")
        onMainActor { [weak self] in self?.sentTrailTransferFailed(stamp) }
    }

    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        deliver(userInfo)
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
                // A watch with no list, asking. Answered with a real sweep
                // rather than the App Group's copy, for the reason
                // ``republishLibrary()`` gives.
                onMainActor { [weak self] in
                    Task { await self?.republishLibrary() }
                }
            case .recordedWalk:
                let walk = try WatchLink.recordedWalk(from: message)
                onMainActor { [weak self] in self?.keep(walk) }
            case .recordingCommand:
                // Handled by the reply-taking door above, which is the only
                // one a command may arrive through. Reaching here means the
                // watch sent one without a reply handler, and performing it
                // would leave the watch with no answer.
                Self.logger.debug("A recordingCommand arrived without a reply handler and was ignored")
            case .sentTrailRequest:
                let request = try WatchLink.sentTrailRequest(from: message)
                onMainActor { [weak self] in self?.answer(request) }
            case .commandOutcome, .libraryDigest, .phoneRecording, .sentTrail, .trailPackage, .walkReceipt:
                // The phone's own outgoing kinds. Arriving here means the
                // watch echoed one back, which nothing does.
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
