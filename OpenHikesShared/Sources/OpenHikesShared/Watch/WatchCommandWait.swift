//
//  WatchCommandWait.swift
//  OpenHikesShared
//
//  Which button on the watch is waiting for the phone, and which answer ends
//  that wait.
//
//  An answer comes back whenever `WCSession` gets round to it. Losing the phone
//  ends the wait at once, so the hiker can press again before the first press
//  has been answered, and that first answer must not free the buttons or word a
//  refusal for the second. So every press keeps its command's identity, which
//  the phone echoes and the watch puts on its own failures, and only the answer
//  to the press still waiting ends the wait. A late one's reading still counts,
//  by its own timestamp (``WatchCommandAnswer/reading(holding:)``).
//

import Foundation

/// The button waiting for the phone's answer, and the refusal the hiker has not
/// yet read.
public struct WatchCommandWait: Equatable, Sendable {
    public private(set) var pending: WatchRecordingCommand?
    /// The sentence the last answered press earned, until the hiker reads it or
    /// presses again.
    public private(set) var refusal: String?

    public init() {
        pending = nil
        refusal = nil
    }

    public var pendingAction: WatchRecordingCommand.Action? { pending?.action }

    /// The hiker pressed `action`: the command to send, unchanged, or `nil`
    /// while another press is still waiting.
    public mutating func press(
        _ action: WatchRecordingCommand.Action,
        id: UUID = UUID()
    ) -> WatchRecordingCommand? {
        guard pending == nil else { return nil }
        let command = WatchRecordingCommand(action: action, id: id)
        refusal = nil
        pending = command
        return command
    }

    /// An answer arrived. Returns whether it ended the wait.
    @discardableResult public mutating func receive(_ answer: WatchCommandAnswer) -> Bool {
        guard let pending, answer.commandID == pending.id else { return false }
        self.pending = nil
        refusal = answer.refusal
        return true
    }

    /// The phone went out of reach: the buttons are free again, and an answer
    /// that lands later is late.
    public mutating func phoneLost() {
        pending = nil
    }

    public mutating func acknowledgeRefusal() {
        refusal = nil
    }
}
