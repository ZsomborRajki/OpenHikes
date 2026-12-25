//
//  RecordingStop.swift
//  OpenHikes
//
//  What a tap on Stop asks, and whose name the save then writes.
//
//  A recording with no line is ended without being named: at once when it
//  holds nothing, and after the discard question when the hiker has put a
//  photograph or a place on it. *No line* is the save's own rule,
//  ``RecordingPreparation/hasWalkedLeg(_:)``, asked of the journal once every
//  waiting fix has merged (``HikeRecorder/settledStopStep()``).
//
//  Siri, Control Center and the watch stop by the same step. They cannot ask
//  the discard question, so a recording that needs it is left running, as is
//  one whose journal cannot be read.
//
//  The alert opens with the offered name selected. A field left as it opened
//  is not a name the hiker typed: see ``RecordingStopName``.

import Foundation
import OpenHikesData
import os

/// What a tap on Stop does first.
nonisolated enum RecordingStopStep: Equatable {
    /// The walk has a line: ask what to call it, with the ways out beside
    /// the name.
    case askName
    /// Too short to be a hike, but it holds photographs or places: ask
    /// before they go with it.
    case confirmDiscard
    /// The journal could not be read, so whether the walk has a line is not
    /// known: say that, and end nothing unasked.
    case couldNotRead
    /// Nothing recorded and nothing attached: end it.
    case endEmpty

    /// - Parameters:
    ///   - hasWalkedLeg: Whether the points kept make a line: see
    ///     ``RecordingPreparation/hasWalkedLeg(_:)``.
    ///   - holdsKeepsakes: Whether the draft carries a photograph or a place.
    init(hasWalkedLeg: Bool, holdsKeepsakes: Bool) {
        if hasWalkedLeg {
            self = .askName
        } else {
            self = holdsKeepsakes ? .confirmDiscard : .endEmpty
        }
    }
}

/// The name the stop alert's field holds when the hiker saves.
nonisolated enum RecordingStopName {
    /// The name the hiker typed, or `nil` when the field says what it opened
    /// with or nothing: the hike then keeps a name it was given on another
    /// device, and else the offered one, as one the app chose.
    /// ``HikeTitleEdit`` is the rename field's rule too.
    static func typed(_ field: String, over offered: String?) -> String? {
        switch HikeTitleEdit.of(field, against: offered ?? "") {
        case .unchanged: nil
        case .renamed(let name): name
        }
    }
}

extension HikeRecorder {
    /// What a tap on Stop does first, as the live figures have it. Never read
    /// in a `body`, because no view observes the accumulator. A recording this
    /// calls empty may not be: the button acts on ``settledStopStep()``.
    var stopStep: RecordingStopStep {
        stopStep(hasWalkedLeg: accumulator.hasWalkedLeg)
    }

    /// What a tap on Stop does first, once every fix the walk has is counted,
    /// or `nil` when there is no longer a recording to stop, or an earlier tap
    /// is still counting.
    ///
    /// A walk the live figures give no line is answered only after the fixes
    /// still on their way to the journal have landed: the widget's wait in the
    /// App Group, and ending on the live figures would throw away a line the
    /// save would have kept. The answer is then the journal's, because a merge
    /// rebuilds the live figures only when no fix lands inside its read.
    ///
    /// Every wait is here, before the answer, so that nothing can land between
    /// an empty answer and the discard it leads to: the caller acts on it
    /// without a suspension, and ``discard()`` stops the sensors before its
    /// own first one.
    func settledStopStep() async -> RecordingStopStep? {
        guard isStoppable, !isSettlingStop else { return nil }
        let live = stopStep
        guard live != .askName, let journal, let sessionID else { return live }
        isSettlingStop = true
        defer { isSettlingStop = false }
        let journaled: Bool
        do {
            // Bounded, because every accepted fix schedules a merge. A walk
            // that keeps getting them is no longer empty, which the last
            // answer says.
            for _ in 0..<Self.journalMergeRefreshAttemptLimit {
                await pendingFixMergeTask?.value
                try await mergePendingWidgetFixes(for: sessionID)
                await journalQueue.drain()
                if pendingFixMergeTask == nil { break }
            }
            let points = try await journal.loadSession()?.points ?? []
            let normalized = await RecordingPreparation.normalizedPointsOffMain(points)
            journaled = RecordingPreparation.hasWalkedLeg(normalized)
        } catch {
            // A journal that cannot be read may still hold a walk, so nothing
            // here decides unasked that it held nothing.
            Self.logger.error(
                "Stop could not count the journal: \(error.publicLogText, privacy: .public)"
            )
            return self.sessionID == sessionID && isStoppable ? .couldNotRead : nil
        }
        guard self.sessionID == sessionID, isStoppable else { return nil }
        return stopStep(hasWalkedLeg: accumulator.hasWalkedLeg || journaled)
    }

    /// The phases Stop is offered in, and the ones
    /// ``stop(customName:offeredTitle:)`` accepts.
    var isStoppable: Bool {
        phase == .waitingForFix || phase == .recording || phase == .paused
    }

    /// Whether the recording `session` names goes on. Another one under way is
    /// not it, nor is one being saved or discarded, whose session is held until
    /// it has been cleaned up.
    func isUnderWay(_ session: UUID?) -> Bool {
        session != nil && session == sessionID && isStoppable && !isDiscarding
    }

    private func stopStep(hasWalkedLeg: Bool) -> RecordingStopStep {
        RecordingStopStep(
            hasWalkedLeg: hasWalkedLeg,
            holdsKeepsakes: mayHoldUnseenKeepsakes
                || (currentHike.map { $0.hasPhotos || !$0.places.isEmpty } ?? false)
        )
    }
}
