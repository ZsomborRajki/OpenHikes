//
//  PhoneLink.swift
//  OpenHikesWatch
//
//  The watch's half of the `WCSession` link, and the only place this target
//  touches WatchConnectivity.
//
//  Which door each payload takes:
//
//  - Requests and finished walks go by `transferUserInfo`, never `sendMessage`,
//    which fails the moment the phone is out of range. The system keeps trying
//    a transfer across relaunches and reboots.
//  - The library arrives as the application context, where the latest wins.
//  - The phone's own recording arrives as a message or not at all.
//  - A button for the phone's recorder goes by `sendMessage` with a reply
//    handler and has no fallback. Delivered late, a Stop would end a hike
//    nobody meant to end any more.
//
//  A transfer on a session that has not activated is a programmer error, so
//  every one goes through ``WatchLinkActivation``.
//
//  Each delegate callback arrives on a background queue and decodes to a
//  `Sendable` value before it hops: `[String: Any]` must not cross to the main
//  actor.
//

import Foundation
import OpenHikesShared
import os
import WatchConnectivity

enum PhoneDelivery: Sendable {
    /// The session finished activating, and the link has sent the requests that
    /// waited for it. Delivered instead of ``reachabilityChanged(_:)``, so the
    /// queue is drained once.
    case activated(isReachable: Bool)
    /// The end of a button's wait: the phone's answer, or the watch's own
    /// failure to get one.
    case commandAnswer(WatchCommandAnswer)
    case library(WatchLibraryDigest)
    /// What the phone's own recorder is doing.
    case phoneRecording(WatchPhoneRecording)
    /// Reachability changed, or an activation failed.
    case reachabilityChanged(Bool)
    /// A trail the hiker sent from the phone, to keep.
    case sentTrail(WatchTrailPackage)
    case trail(WatchTrailPackage)
    case walkKept(UUID)
}

@MainActor
@Observable
final class PhoneLink: NSObject {
    nonisolated private static let logger = Logger(subsystem: "OpenHikesWatch", category: "PhoneLink")

    /// Whether the phone can be spoken to right now. Not the same as paired: a
    /// phone in a rucksack is paired and unreachable.
    private(set) var isReachable = false
    /// `false` on a watch whose companion app has been deleted, which the
    /// screen words differently from out of range.
    private(set) var isCompanionInstalled = true

    @ObservationIgnored private var session: WCSession?
    @ObservationIgnored private var onDelivery: (@MainActor (PhoneDelivery) -> Void)?
    /// Which finished walks are crossing, and when an unacknowledged one is due
    /// another offer.
    @ObservationIgnored private var delivery = WatchWalkDelivery()
    /// Whether the session has finished activating, and the requests that wait
    /// for it.
    @ObservationIgnored private var activation = WatchLinkActivation()

    /// Starts the session.
    ///
    /// - Parameter onDelivery: where decoded payloads go. Handed in rather than
    ///   published as state, because an `@Observable` property would collapse
    ///   the second of two equal events.
    func activate(onDelivery: @escaping @MainActor (PhoneDelivery) -> Void) {
        guard WCSession.isSupported() else {
            Self.logger.error("WCSession is unsupported on this device")
            return
        }
        self.onDelivery = onDelivery
        let shared = WCSession.default
        session = shared
        shared.delegate = self
        if activation.begin() { shared.activate() }
    }

    /// Tries a session that failed to activate again, and does nothing for any
    /// other.
    func retryActivation() {
        guard let session, activation.begin() else { return }
        session.activate()
    }

    /// Asks the phone for a trail's geometry.
    ///
    /// - Parameter request: the selection's request, sent unchanged: its
    ///   identity is what an answer is matched on.
    func requestTrail(_ request: WatchTrailRequest) {
        guard activation.allowsTransfers else {
            activation.hold(request)
            return
        }
        // The latest wins, because the watch holds one trail. Otherwise a trail
        // opened five times out of range would be answered five times.
        for outstanding in session?.outstandingUserInfoTransfers ?? []
        where WatchLink.kind(of: outstanding.userInfo) == .trailRequest {
            outstanding.cancel()
        }
        transfer { try WatchLink.message(request) }
    }

    /// Asks the phone for the trails sent to this watch that it keeps no good
    /// copy of. One still queued is folded into this one rather than replaced,
    /// because it may ask for a trail this one does not.
    func requestSentTrails(_ request: WatchSentTrailRequest) {
        guard activation.allowsTransfers else {
            activation.hold(request)
            return
        }
        var queued: [WatchSentTrailRequest] = []
        for outstanding in session?.outstandingUserInfoTransfers ?? []
        where WatchLink.kind(of: outstanding.userInfo) == .sentTrailRequest {
            if let earlier = try? WatchLink.sentTrailRequest(from: outstanding.userInfo) { queued.append(earlier) }
            outstanding.cancel()
        }
        let merged = request.merging(queued)
        transfer { try WatchLink.message(merged) }
    }

    /// Sends a finished walk, which stays on ``WatchStore``'s queue until its
    /// receipt arrives. Does nothing for a walk already crossing or not yet due
    /// again, or before activation: the queue keeps it, and a later drain
    /// offers it.
    ///
    /// - Returns: whether an active session took it, the only way it is
    ///   recorded as crossing.
    @discardableResult func send(_ walk: WatchRecordedWalk) -> Bool {
        let sessionID = walk.sessionID
        return delivery.offer(sessionID, at: .now, on: activation) {
            isCrossing(sessionID)
        } transfer: {
            transfer { try WatchLink.message(walk) }
        }
    }

    /// Whether a queued walk would be sent if it were offered now. A drain asks
    /// before it reads the walk off disk, which is the expensive half.
    /// ``send(_:)`` asks again.
    func isDue(_ sessionID: UUID) -> Bool {
        delivery.isDue(sessionID, at: .now, on: activation) { isCrossing(sessionID) }
    }

    /// Forgets that a walk was ever sent, once the phone's receipt has taken it
    /// off the disk queue.
    func forget(_ sessionID: UUID) {
        delivery.receiptArrived(sessionID)
    }

    /// Whether `WCSession` still holds a transfer of this walk. Asked on the
    /// main actor for every walk on the queue after a launch, so it reads each
    /// session ID from beside its payload rather than decode whole recordings.
    private func isCrossing(_ sessionID: UUID) -> Bool {
        guard let session else { return false }
        return session.outstandingUserInfoTransfers.contains { pending in
            WatchLink.recordedWalkSessionID(in: pending.userInfo) == sessionID
        }
    }

    /// `WCSession` is done with a walk's transfer, delivered or not.
    private func walkTransferFinished(_ sessionID: UUID) {
        delivery.transferFinished(sessionID, at: .now)
    }

    /// Asks the phone for the library, which comes back as an ordinary
    /// application context.
    ///
    /// At most one at a time: ``WatchModel/askForLibraryIfEmpty()`` asks again
    /// and again when no phone answers, and the system keeps every transfer it
    /// is handed across relaunches.
    func requestLibrary() {
        guard activation.allowsTransfers else {
            activation.holdLibraryRequest()
            return
        }
        guard !hasOutstandingLibraryRequest else { return }
        transfer { try WatchLink.message(WatchLibraryRequest()) }
    }

    private var hasOutstandingLibraryRequest: Bool {
        guard let session else { return false }
        return session.outstandingUserInfoTransfers.contains { pending in
            WatchLink.kind(of: pending.userInfo) == .libraryRequest
        }
    }

    /// Presses a button on the phone's recorder, or reports it refused when it
    /// cannot be delivered now.
    func send(_ command: WatchRecordingCommand) {
        guard let session, session.isReachable else {
            deliverRefusal(of: command, saying: "Your iPhone is out of range.")
            return
        }
        let encoded: [String: Any]
        do {
            encoded = try WatchLink.message(command)
        } catch {
            Self.logger.error("A command could not be encoded: \(error.localizedDescription, privacy: .public)")
            deliverRefusal(of: command, saying: "That didn’t reach your iPhone.")
            return
        }
        session.sendMessage(encoded) { @Sendable [weak self] reply in
            // Decoded on the queue it arrives on. `@Sendable`, or both handlers
            // are main-actor isolated and trap when WatchConnectivity calls
            // them on its own queue (*Concurrency* in `AGENTS.md`).
            guard let outcome = try? WatchLink.commandOutcome(from: reply) else {
                // The phone replies with an empty dictionary when it cannot
                // encode an outcome, and that has to end the wait too, or every
                // button stays disabled.
                onMainActor { self?.deliverRefusal(of: command, saying: "Your iPhone couldn’t answer that.") }
                return
            }
            onMainActor { self?.onDelivery?(.commandAnswer(.answered(outcome))) }
        } errorHandler: { @Sendable [weak self] error in
            Self.logger.debug("A command failed: \(error.localizedDescription, privacy: .public)")
            onMainActor { self?.deliverRefusal(of: command, saying: "That didn’t reach your iPhone.") }
        }
    }

    /// Ends the wait for a command the watch got no answer to, claiming nothing
    /// about the phone's recorder. The reason is a resource rather than a
    /// `String`, so that the sentences reach the watch's String Catalog.
    private func deliverRefusal(of command: WatchRecordingCommand, saying reason: LocalizedStringResource) {
        onDelivery?(.commandAnswer(.undelivered(commandID: command.id, reason: String(localized: reason))))
    }

    /// Sends whatever `build` encodes, or logs why nothing went. Encoding fails
    /// only on a non-finite `Double`.
    ///
    /// - Returns: whether the system took it.
    @discardableResult private func transfer(_ build: () throws -> [String: Any]) -> Bool {
        guard let session, activation.allowsTransfers else { return false }
        do {
            session.transferUserInfo(try build())
            return true
        } catch {
            Self.logger.error(
                "A message to the phone could not be encoded: \(error.localizedDescription, privacy: .public)"
            )
            return false
        }
    }

    /// The delegate answered. The requests go before the delivery, so the drain
    /// it starts finds them queued. A failure sends nothing, and
    /// ``WatchLinkActivation`` keeps what it holds for ``retryActivation()``.
    private func activationFinished(activated: Bool, reachable: Bool) {
        guard let release = activation.finished(activated: activated) else {
            onDelivery?(.reachabilityChanged(reachable))
            return
        }
        if release.asksForLibrary { requestLibrary() }
        if let request = release.trailRequest { requestTrail(request) }
        if let request = release.sentTrailRequest { requestSentTrails(request) }
        onDelivery?(.activated(isReachable: reachable))
    }
}

nonisolated extension PhoneLink: WCSessionDelegate {
    func session(
        _ session: WCSession,
        activationDidCompleteWith state: WCSessionActivationState,
        error: Error?
    ) {
        if let error {
            Self.logger.error("Session activation failed: \(error.localizedDescription, privacy: .public)")
        }
        let activated = state == .activated
        let reachable = session.isReachable
        let installed = session.isCompanionAppInstalled
        onMainActor { [weak self] in
            self?.isReachable = reachable
            self?.isCompanionInstalled = installed
            self?.activationFinished(activated: activated, reachable: reachable)
        }
        // `didReceiveApplicationContext` reports only a change. A library the
        // phone published before this app was installed is here, and the
        // delegate stays silent about it.
        let waiting = session.receivedApplicationContext
        if !waiting.isEmpty { deliver(waiting) }
    }

    func sessionReachabilityDidChange(_ session: WCSession) {
        let reachable = session.isReachable
        onMainActor { [weak self] in
            self?.isReachable = reachable
            self?.onDelivery?(.reachabilityChanged(reachable))
        }
    }

    /// A walk's transfer ended. Delivered is not kept: the phone withholds the
    /// receipt for a walk it could not save, so this never touches the disk
    /// queue.
    func session(_ session: WCSession, didFinish userInfoTransfer: WCSessionUserInfoTransfer, error: Error?) {
        guard let sessionID = WatchLink.recordedWalkSessionID(in: userInfoTransfer.userInfo) else { return }
        if let error {
            Self.logger.error("A walk's transfer failed: \(error.localizedDescription, privacy: .public)")
        }
        onMainActor { [weak self] in self?.walkTransferFinished(sessionID) }
    }

    func session(_ session: WCSession, didReceiveApplicationContext context: [String: Any]) {
        deliver(context)
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        deliver(message)
    }

    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        deliver(userInfo)
    }

    /// Decodes on the delivering queue and hands a `Sendable` value across.
    private func deliver(_ message: [String: Any]) {
        guard let kind = WatchLink.kind(of: message) else {
            Self.logger.debug("A message arrived with no kind this build knows")
            return
        }
        do {
            guard let delivery = try Self.delivery(of: kind, in: message) else { return }
            onMainActor { [weak self] in self?.onDelivery?(delivery) }
        } catch {
            Self.logger.error(
                """
                A \(kind.rawValue, privacy: .public) message was refused: \
                \(error.localizedDescription, privacy: .public)
                """
            )
        }
    }

    /// What `message` says to the model, or `nil` for a kind only the watch
    /// sends.
    private static func delivery(of kind: WatchMessageKind, in message: [String: Any]) throws -> PhoneDelivery? {
        switch kind {
        case .libraryDigest:
            return .library(try WatchLink.libraryDigest(from: message))
        case .trailPackage:
            return .trail(try WatchLink.trailPackage(from: message))
        case .sentTrail:
            return .sentTrail(try WatchLink.sentTrail(from: message))
        case .walkReceipt:
            return .walkKept(try WatchLink.walkReceipt(from: message).sessionID)
        case .phoneRecording:
            return .phoneRecording(try WatchLink.phoneRecording(from: message))
        case .commandOutcome:
            return .commandAnswer(.answered(try WatchLink.commandOutcome(from: message)))
        case .libraryRequest:
            logger.debug("A library request arrived at the watch, which is where they are sent from")
            return nil
        case .recordingCommand, .recordedWalk, .sentTrailRequest, .trailRequest:
            logger.debug("Ignoring \(kind.rawValue, privacy: .public), which the watch sends rather than receives")
            return nil
        }
    }
}
