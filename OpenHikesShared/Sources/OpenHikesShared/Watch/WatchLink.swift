//
//  WatchLink.swift
//  OpenHikesShared
//
//  The envelope every message between the phone and the watch travels in, and
//  the one place either side encodes or decodes one.
//
//  ## Why an envelope at all
//
//  `WCSession` hands both sides a `[String: Any]` of property-list types and
//  says nothing about what is in it. Left at that, each screen that sends
//  something invents a key, and each handler guesses at what it received —
//  which is the same drift `SharedStore` exists to prevent across the App
//  Group, in a place with one more process and no file to look at afterwards.
//
//  So a message is two keys: a ``WatchMessageKind`` naming what it is, and the
//  payload's bytes. The bytes are JSON rather than a nested dictionary because
//  the payloads are already `Codable` for the App Group, and because
//  `WCSession` accepts `Data` as a property-list type — so a payload crosses
//  the link and lands in the container in the same encoding, and nothing has
//  to describe it twice.
//
//  ## One key more, for a finished walk
//
//  A recorded walk also carries its session ID beside the bytes. Not for the
//  phone, which reads the ID out of the payload like any other field and never
//  looks at the key, but for the watch, which needs only that ID from its own
//  transfers: on the main actor, searching `WCSession`'s queue for every walk
//  on its disk queue after a launch, and on the delegate's queue for each
//  transfer that finishes. The bytes are the whole recording, so reading the
//  ID out of them decoded queued recordings fix by fix to compare one field
//  (#1371). The key makes it a dictionary lookup.
//
//  It is written by the function that writes the bytes, so the two cannot
//  disagree. A transfer outlives the build that queued it, so a walk without
//  the key — queued before an update — is still read from its bytes, and is
//  adopted rather than sent a second time. The phone is untouched either way:
//  every build of it reads the kind and the bytes and nothing else, so a newer
//  watch's extra key and an older watch's missing one look the same to it.
//
//  A trail sent from the phone carries its hike and the time it was read the
//  same way, for the phone: sending a later read, or taking the hike off, it
//  cancels the copies of that hike still in its queue. The watch reads only
//  the bytes.
//
//  ## Version checking is the link's job, not the receiver's
//
//  The two sides of this link are different binaries that a hiker updates
//  independently: a watch can sit on last month's build for weeks. So every
//  decode peeks at ``SharedPayload/schemaVersion`` before a field is
//  interpreted, exactly as `SharedStore.decode` does, and a payload from a
//  version this build does not know is refused as one rather than half-read.
//  ``WatchLinkFailure/unsupportedVersion(_:found:supported:)`` is what a
//  caller shows or logs; there is nothing else useful it can do.
//

import Foundation

/// What a message is. A `String` raw value for the reason every other wire
/// enum here has one: legible in a log, and stable if the cases are reordered.
public enum WatchMessageKind: String, Codable, Sendable, CaseIterable {
    /// Phone → watch, as the *reply* to a command. What the phone did about
    /// it, and the state that resulted either way.
    case commandOutcome = "commandOutcome"
    /// Phone → watch. The hiker's trails, as a list to choose from.
    case libraryDigest = "libraryDigest"
    /// Watch → phone. "Send me the list again."
    ///
    /// The pull half of the library. The push half is an application context,
    /// which is the right transport for it and still leaves one case
    /// uncovered: a watch app *installed while the phone app was already
    /// running* has no context waiting for it and no change coming, so it sat
    /// on an empty list telling the hiker to open an app that was open. This
    /// is the watch saying so itself.
    case libraryRequest = "libraryRequest"
    /// Phone → watch. What the phone's own recorder is doing, so the watch
    /// can show it and drive it. See ``WatchPhoneRecording``.
    case phoneRecording = "phoneRecording"
    /// Watch → phone. A finished recording, to be kept as a hike.
    case recordedWalk = "recordedWalk"
    /// Watch → phone. A button on the watch, for the phone's recorder.
    case recordingCommand = "recordingCommand"
    /// Phone → watch. A trail the hiker sent from the phone's hike screen,
    /// asked for by nobody on the watch, to keep there while the library
    /// lists it as sent — see ``WatchSentTrailShelf``. A ``WatchTrailPackage``
    /// like an answer, under a kind of its own so the watch never takes one
    /// for the other: an answer replaces the trail a screen is waiting on, a
    /// sent trail waits until the hiker opens it.
    case sentTrail = "sentTrail"
    /// Watch → phone. "Send me these sent trails again, to keep": the ones
    /// the library lists as sent and the watch keeps no copy of — see
    /// ``WatchSentTrailRequest``. Answered as ``sentTrail``.
    case sentTrailRequest = "sentTrailRequest"
    /// Phone → watch. The trail's geometry, answering a request.
    case trailPackage = "trailPackage"
    /// Watch → phone. "Send me this trail's line."
    case trailRequest = "trailRequest"
    /// Phone → watch. "That walk is saved; you can let it go."
    case walkReceipt = "walkReceipt"
}

/// Why a message could not be read.
public enum WatchLinkFailure: LocalizedError, Equatable, Sendable {
    /// The bytes were the right format and the wrong shape.
    case malformed(WatchMessageKind, detail: String)
    /// The kind was known and the bytes were missing.
    case missingBody(WatchMessageKind)
    /// The dictionary carried no kind, or one this build does not know. Not an
    /// error worth showing anybody — a newer build on the other wrist is the
    /// likeliest cause — but it is worth being able to see in a log.
    case unrecognizedKind(String?)
    /// The payload announced a format this build does not read.
    case unsupportedVersion(WatchMessageKind, found: Int, supported: Int)

    public var errorDescription: String? {
        switch self {
        case let .malformed(kind, detail):
            "A \(kind.rawValue) message could not be read: \(detail)"
        case let .missingBody(kind):
            "A \(kind.rawValue) message arrived with nothing in it."
        case let .unrecognizedKind(raw):
            "The other device sent a message this version doesn’t recognize (\(raw ?? "no kind"))."
        case let .unsupportedVersion(kind, found, supported):
            "A \(kind.rawValue) message is in format \(found); this version reads \(supported)."
        }
    }
}

/// Encoding and decoding the one envelope, shared by both sides.
public enum WatchLink {
    static let kindKey = "kind"
    static let bodyKey = "body"
    /// A recorded walk's session, beside its bytes. See this file's header.
    static let sessionKey = "session"
    /// A sent trail's hike and when it was read, beside its bytes, for the
    /// phone to find the copies of one hike still queued without decoding
    /// each — see ``sentTrailStamp(in:)``.
    static let hikeKey = "hike"
    static let readAtKey = "readAt"

    /// Reads a versioned payload back out, refusing a format this build does
    /// not know before any field is interpreted.
    ///
    /// Internal, and the typed accessors below are the way in. That is not
    /// access-level tidiness: a generic pair of `encode`/`decode` lets a
    /// caller put a ``WatchTrailRequest`` in an envelope labelled
    /// ``WatchMessageKind/recordedWalk``, and the receiver would then fail to
    /// decode a message that was never wrong on the wire — the hardest kind of
    /// bug to find across two binaries with no shared log. Pairing each kind
    /// with exactly one type in one place makes that unspellable. It is also
    /// what keeps ``SharedPayload`` internal, which is where it belongs: it
    /// describes how this package versions its own files, not something a
    /// consumer conforms to.
    static func payload<Payload: SharedPayload>(
        _ type: Payload.Type,
        of kind: WatchMessageKind,
        from message: [String: Any]
    ) throws(WatchLinkFailure) -> Payload {
        guard let data = message[bodyKey] as? Data else { throw .missingBody(kind) }
        do throws(SharedPayloadReadFailure) {
            return try Payload.decodeCurrentFormat(from: data)
        } catch {
            switch error {
            case let .unsupportedVersion(found, supported):
                throw .unsupportedVersion(kind, found: found, supported: supported)
            case let .malformed(detail):
                throw .malformed(kind, detail: detail)
            }
        }
    }

    /// Wraps a payload for `WCSession`.
    ///
    /// Throws only what `JSONEncoder` throws, which for these payloads means a
    /// non-finite `Double` — a latitude that is `nan` because a receiver gave
    /// one. Worth propagating rather than swallowing: the alternative is a
    /// message that silently never goes.
    static func message(
        _ kind: WatchMessageKind,
        _ payload: some Encodable & Sendable
    ) throws -> [String: Any] {
        [kindKey: kind.rawValue, bodyKey: try JSONEncoder().encode(payload)]
    }

    /// What kind of message this is, without reading its body.
    ///
    /// `nil` rather than a throw, because the first thing either side does
    /// with a delivery is switch on this, and a message from a build that
    /// knows a kind this one does not is an ordinary thing rather than a
    /// failure.
    public static func kind(of message: [String: Any]) -> WatchMessageKind? {
        (message[kindKey] as? String).flatMap(WatchMessageKind.init(rawValue:))
    }
}

// MARK: Message payloads

/// One pair of functions per ``WatchMessageKind``, which is the whole
/// vocabulary of this link. Adding a kind without adding its pair here leaves
/// it unsendable and unreadable, which is the intended amount of friction.
public extension WatchLink {
    static func message(_ digest: WatchLibraryDigest) throws -> [String: Any] {
        try message(.libraryDigest, digest)
    }

    static func libraryDigest(from message: [String: Any]) throws(WatchLinkFailure) -> WatchLibraryDigest {
        try payload(WatchLibraryDigest.self, of: .libraryDigest, from: message)
    }

    static func message(_ request: WatchTrailRequest) throws -> [String: Any] {
        try message(.trailRequest, request)
    }

    static func trailRequest(from message: [String: Any]) throws(WatchLinkFailure) -> WatchTrailRequest {
        try payload(WatchTrailRequest.self, of: .trailRequest, from: message)
    }

    static func message(_ package: WatchTrailPackage) throws -> [String: Any] {
        try message(.trailPackage, package)
    }

    static func trailPackage(from message: [String: Any]) throws(WatchLinkFailure) -> WatchTrailPackage {
        try payload(WatchTrailPackage.self, of: .trailPackage, from: message)
    }

    /// The one kind whose payload type another kind shares, so its writer
    /// takes a label: a package sent unasked is not the answer to a request.
    static func message(sentTrail package: WatchTrailPackage) throws -> [String: Any] {
        var message = try message(.sentTrail, package)
        message[hikeKey] = package.hikeID.uuidString
        message[readAtKey] = package.sentAt.timeIntervalSince1970
        return message
    }

    static func sentTrail(from message: [String: Any]) throws(WatchLinkFailure) -> WatchTrailPackage {
        try payload(WatchTrailPackage.self, of: .sentTrail, from: message)
    }

    /// Which hike a sent trail is and when it was read, from beside its
    /// bytes, or `nil` for any other kind. For the phone, which looks through
    /// its own queue for an earlier copy of the same hike to cancel when it
    /// sends a later one, or takes the hike off.
    static func sentTrailStamp(in message: [String: Any]) -> WatchSentTrailStamp? {
        guard kind(of: message) == .sentTrail,
              let hikeID = (message[hikeKey] as? String).flatMap(UUID.init(uuidString:)),
              let readAt = message[readAtKey] as? TimeInterval
        else { return nil }
        return WatchSentTrailStamp(hikeID: hikeID, readAt: Date(timeIntervalSince1970: readAt))
    }

    static func message(_ request: WatchSentTrailRequest) throws -> [String: Any] {
        try message(.sentTrailRequest, request)
    }

    static func sentTrailRequest(
        from message: [String: Any]
    ) throws(WatchLinkFailure) -> WatchSentTrailRequest {
        try payload(WatchSentTrailRequest.self, of: .sentTrailRequest, from: message)
    }

    static func message(_ walk: WatchRecordedWalk) throws -> [String: Any] {
        var message = try message(.recordedWalk, walk)
        message[sessionKey] = walk.sessionID.uuidString
        return message
    }

    static func recordedWalk(from message: [String: Any]) throws(WatchLinkFailure) -> WatchRecordedWalk {
        try payload(WatchRecordedWalk.self, of: .recordedWalk, from: message)
    }

    /// Which walk a message carries, read from beside its bytes rather than
    /// out of them.
    ///
    /// `nil` for any other kind. A walk queued by a build from before
    /// ``sessionKey`` has no key, and is read from its bytes the way every
    /// walk once was — `nil` if they do not decode. That is the cost the key
    /// removes, paid only for the transfers an update found still crossing.
    static func recordedWalkSessionID(in message: [String: Any]) -> UUID? {
        guard kind(of: message) == .recordedWalk else { return nil }
        if let carried = (message[sessionKey] as? String).flatMap(UUID.init(uuidString:)) { return carried }
        return (try? recordedWalk(from: message))?.sessionID
    }

    static func message(_ receipt: WatchWalkReceipt) throws -> [String: Any] {
        try message(.walkReceipt, receipt)
    }

    static func walkReceipt(from message: [String: Any]) throws(WatchLinkFailure) -> WatchWalkReceipt {
        try payload(WatchWalkReceipt.self, of: .walkReceipt, from: message)
    }

    /// Encoded but never decoded, which is why this kind has no reader beside
    /// it while every other one does.
    ///
    /// ``WatchLibraryRequest`` carries a schema version and nothing else: it
    /// is a watch with no list saying so. The phone answers the *kind* by
    /// sweeping its library — see ``WatchSessionCoordinator`` — and never asks
    /// what was in the message, because there is nothing in it to ask about.
    /// A decoder existed here for symmetry, and symmetry is not a caller.
    static func message(_ request: WatchLibraryRequest) throws -> [String: Any] {
        try message(.libraryRequest, request)
    }

    static func message(_ recording: WatchPhoneRecording) throws -> [String: Any] {
        try message(.phoneRecording, recording)
    }

    static func phoneRecording(from message: [String: Any]) throws(WatchLinkFailure) -> WatchPhoneRecording {
        try payload(WatchPhoneRecording.self, of: .phoneRecording, from: message)
    }

    static func message(_ command: WatchRecordingCommand) throws -> [String: Any] {
        try message(.recordingCommand, command)
    }

    static func recordingCommand(from message: [String: Any]) throws(WatchLinkFailure) -> WatchRecordingCommand {
        try payload(WatchRecordingCommand.self, of: .recordingCommand, from: message)
    }

    static func message(_ outcome: WatchCommandOutcome) throws -> [String: Any] {
        try message(.commandOutcome, outcome)
    }

    static func commandOutcome(from message: [String: Any]) throws(WatchLinkFailure) -> WatchCommandOutcome {
        try payload(WatchCommandOutcome.self, of: .commandOutcome, from: message)
    }
}
