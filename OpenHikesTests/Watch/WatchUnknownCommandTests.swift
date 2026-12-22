//
//  WatchUnknownCommandTests.swift
//  OpenHikesTests
//
//  A button from a watch on another build, asking for something this phone
//  does not know. The watch holds every button disabled until it is answered,
//  so the phone has to reply even to a command it cannot read.
//

import Foundation
@testable import OpenHikes
@testable import OpenHikesShared
import Testing
import WatchConnectivity

@Suite("A command from a watch on another build")
struct WatchUnknownCommandTests {
    @Test("a command this phone does not know is answered, with a reply the watch reads as no outcome")
    func anUnknownCommandIsAnswered() throws {
        let defaults = try #require(UserDefaults(suiteName: "watch-unknown-command-\(UUID().uuidString)"))
        let coordinator = WatchSessionCoordinator(container: try Fixture.modelContainer(), defaults: defaults)
        var message = try WatchLink.message(WatchRecordingCommand(action: .pause))
        let body = try #require(message[WatchLink.bodyKey] as? Data)
        let known = try #require(String(bytes: body, encoding: .utf8))
        let unknown = known.replacingOccurrences(of: #""pause""#, with: #""start""#)
        try #require(unknown != known)
        message[WatchLink.bodyKey] = Data(unknown.utf8)

        var replies: [[String: Any]] = []
        // The session is only the delegate's argument: nothing activates it.
        coordinator.session(.default, didReceiveMessage: message) { replies.append($0) }

        #expect(replies.count == 1)
        let reply = try #require(replies.first)
        #expect(throws: WatchLinkFailure.self) { try WatchLink.commandOutcome(from: reply) }
    }
}
