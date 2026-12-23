//
//  CommunityMailPhaseTests.swift
//  OpenHikesTests
//
//  What handing a report or a removal request to the mail app leads to.
//

import Foundation
@testable import OpenHikes
import SwiftUI
import Testing

/// Mail is a hiker's only way to report a hike or ask for theirs back, so
/// each answer the system can give has to leave them with the message.
@MainActor
@Suite("Community mail handoff")
struct CommunityMailPhaseTests {
    private static let mail = URL(string: "mailto:reviewer@example.com?subject=Report")

    @Test("a message something opened is handed off, and one nothing opened is not", arguments: [true, false])
    func answerDecidesThePhase(isAccepted: Bool) async {
        var opened: [URL] = []
        var phases: [CommunityMailPhase] = []
        let openURL = OpenURLAction { url in
            opened.append(url)
            return isAccepted ? .handled : .discarded
        }

        CommunityMailPhase.send(Self.mail, through: openURL) { phases.append($0) }
        await settleDelegateHop(until: "the mail app's answer") { !phases.isEmpty }

        #expect(opened == [Self.mail])
        #expect(phases == [isAccepted ? .handedOff : .noMailApp])
    }

    @Test("a message that cannot be formed opens nothing, and says no mail app answered")
    func unformedMessage() {
        var phases: [CommunityMailPhase] = []
        let openURL = OpenURLAction { url in
            Issue.record("Nothing was composed, and yet \(url) was opened")
            return .handled
        }

        CommunityMailPhase.send(nil, through: openURL) { phases.append($0) }

        #expect(phases == [.noMailApp])
    }
}
