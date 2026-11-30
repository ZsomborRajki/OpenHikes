//
//  MarkedFeedReader.swift
//  OpenHikesTests
//
//  Reads one ``EventFeed`` the way ``FeedReader`` does, and can put a marker
//  of its own in after whatever the feed has sent.
//
//  What a claim that *nothing was sent* waits on. A message that was not sent
//  leaves nothing to wait for, and a fixed number of turns given to the
//  reader is an amount of progress that depends on how busy the machine is —
//  see `SettleSupport.swift`. ``EventFeed/events(into:as:)`` yields to the
//  reader's stream as each message is sent, so the stream holds the feed's
//  messages and the markers in the order they were sent: once a marker has
//  been read, everything the feed sent before it has been read too.
//

import Foundation
import Testing

@MainActor
final class MarkedFeedReader<Message: Sendable> {
    enum Item: Sendable {
        case message(Message)
        case marker
    }

    /// The feed's messages read so far, in order, markers left out.
    var received: [Message] {
        reader.received.compactMap { item in
            guard case .message(let message) = item else { return nil }
            return message
        }
    }

    private let continuation: AsyncStream<Item>.Continuation
    private let reader: FeedReader<Item>
    private let leave: @Sendable () -> Void
    private var markersSent = 0

    /// - Parameter join: Joins the feed to the stream this reads, as one of
    ///   the `…(into:as:)` readers the app's feeds offer does, mapping each
    ///   message to ``Item/message(_:)``. Returns what takes it out again.
    init(_ join: (AsyncStream<Item>.Continuation) -> @Sendable () -> Void) {
        let (stream, feedContinuation) = AsyncStream<Item>.makeStream()
        continuation = feedContinuation
        reader = FeedReader(stream)
        leave = join(feedContinuation)
    }

    /// Puts a marker in after everything the feed has sent so far, and waits
    /// until it has been read.
    func drain(sourceLocation: SourceLocation = #_sourceLocation) async {
        markersSent += 1
        let expected = markersSent
        continuation.yield(.marker)
        await settleDelegateHop(
            until: "a marker sent after the feed's messages to be read",
            sourceLocation: sourceLocation
        ) { [reader] in
            reader.received.count { item in
                if case .marker = item { true } else { false }
            } == expected
        }
    }

    nonisolated deinit {
        leave()
        continuation.finish()
    }
}
