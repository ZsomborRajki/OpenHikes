//
//  WatchLink.swift
//  OpenHikesShared
//
//  The envelope every message between the phone and the watch travels in, and
//  the one place either side encodes or decodes one: a ``WatchMessageKind``
//  naming what it is, and the payload's JSON bytes.
//
//  A recorded walk's bytes cross as the file ``WatchWalkQueue`` wrote, the one
//  payload encoded elsewhere, and the rest of its envelope as the file's
//  metadata. Its session ID is there for the watch, to find a walk among its own
//  queued transfers. A sent trail carries its hike and the time it was read the
//  same way, for the phone to find the copies it should cancel. Neither key is
//  read by the receiver.
//
//  The two sides are different binaries that update independently: a watch can
//  sit on last month's build for weeks. So every decode checks
//  ``SharedPayload/schemaVersion`` before a field is interpreted, and refuses a
//  version this build does not know.
//

import Foundation

/// What a message is. The raw values cross the link, so they are stable.
public enum WatchMessageKind: String, Codable, Sendable, CaseIterable {
    /// Phone → watch, as the reply to a command.
    case commandOutcome = "commandOutcome"
    /// Phone → watch. The hiker's trails, as a list to choose from.
    case libraryDigest = "libraryDigest"
    /// Watch → phone. "Send me the list again": see ``WatchLibraryRequest``.
    case libraryRequest = "libraryRequest"
    /// Phone → watch. What the phone's own recorder is doing.
    case phoneRecording = "phoneRecording"
    /// Watch → phone. A finished recording, to be kept as a hike. The one kind
    /// that crosses as a file.
    case recordedWalk = "recordedWalk"
    /// Watch → phone. A button on the watch, for the phone's recorder.
    case recordingCommand = "recordingCommand"
    /// Phone → watch. A trail the hiker sent from the phone's hike screen, to
    /// keep there while the library lists it as sent. A ``WatchTrailPackage``
    /// like an answer, under a kind of its own: an answer replaces the trail a
    /// screen is waiting on, and a sent trail waits until the hiker opens it.
    case sentTrail = "sentTrail"
    /// Watch → phone. "Send me these sent trails again, to keep." Answered as
    /// ``sentTrail``.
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
    case malformed(WatchMessageKind, detail: String)
    case missingBody(WatchMessageKind)
    /// The dictionary carried no kind, or one this build does not know, most
    /// likely from a newer build on the other device.
    case unrecognizedKind(String?)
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

public enum WatchLink {
    static let kindKey = "kind"
    static let bodyKey = "body"
    /// A recorded walk's session, beside its file.
    static let sessionKey = "session"
    /// A sent trail's hike and when it was read, beside its bytes.
    static let hikeKey = "hike"
    static let readAtKey = "readAt"

    /// Reads a versioned payload back out, refusing an unknown format first.
    ///
    /// Internal: a public generic pair would let a caller put a
    /// ``WatchTrailRequest`` in an envelope labeled
    /// ``WatchMessageKind/recordedWalk``. The typed accessors below pair each
    /// kind with one type.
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

    /// Wraps a payload for `WCSession`. Throws for a non-finite `Double`, such
    /// as a latitude that is `nan`.
    static func message(
        _ kind: WatchMessageKind,
        _ payload: some Encodable & Sendable
    ) throws -> [String: Any] {
        [kindKey: kind.rawValue, bodyKey: try JSONEncoder().encode(payload)]
    }

    /// What kind of message this is, without reading its body. `nil` rather
    /// than a throw, because a message from a build that knows another kind is
    /// an ordinary thing.
    public static func kind(of message: [String: Any]) -> WatchMessageKind? {
        (message[kindKey] as? String).flatMap(WatchMessageKind.init(rawValue:))
    }
}

// MARK: Message payloads

/// One pair of functions per ``WatchMessageKind``. A kind without its pair here
/// is unsendable and unreadable.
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

    /// Labeled, because its payload type is an answer's too.
    static func message(sentTrail package: WatchTrailPackage) throws -> [String: Any] {
        var message = try message(.sentTrail, package)
        message[hikeKey] = package.hikeID.uuidString
        message[readAtKey] = package.sentAt.timeIntervalSince1970
        return message
    }

    static func sentTrail(from message: [String: Any]) throws(WatchLinkFailure) -> WatchTrailPackage {
        try payload(WatchTrailPackage.self, of: .sentTrail, from: message)
    }

    /// Which hike a sent trail is and when it was read, from beside its bytes,
    /// or `nil` for any other kind.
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

    /// What crosses beside a recorded walk's file.
    static func fileMetadata(ofWalk sessionID: UUID) -> [String: Any] {
        [kindKey: WatchMessageKind.recordedWalk.rawValue, sessionKey: sessionID.uuidString]
    }

    /// Which walk a file is, from its metadata, or `nil` for any other kind.
    static func walkSessionID(inFileMetadata metadata: [String: Any]) -> UUID? {
        guard kind(of: metadata) == .recordedWalk else { return nil }
        return (metadata[sessionKey] as? String).flatMap(UUID.init(uuidString:))
    }

    /// The message a file crossed as, with its bytes read into the body.
    static func message(fromFileAt url: URL, metadata: [String: Any]) throws -> [String: Any] {
        var message = metadata
        message[bodyKey] = try Data(contentsOf: url)
        return message
    }

    static func recordedWalk(from message: [String: Any]) throws(WatchLinkFailure) -> WatchRecordedWalk {
        try payload(WatchRecordedWalk.self, of: .recordedWalk, from: message)
    }

    static func message(_ receipt: WatchWalkReceipt) throws -> [String: Any] {
        try message(.walkReceipt, receipt)
    }

    static func walkReceipt(from message: [String: Any]) throws(WatchLinkFailure) -> WatchWalkReceipt {
        try payload(WatchWalkReceipt.self, of: .walkReceipt, from: message)
    }

    /// Never decoded, so it has no reader: the phone answers the kind, and
    /// there is nothing in the message to read.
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
