//
//  RecordingCard.swift
//  OpenHikes
//
//  The recording screen's card: the trail underfoot, what a failed save or an
//  unreadable recording needs, the notices, and the numbers. The phase and the
//  controls are the bar's, which is on screen at every detent: see
//  ``RecordingBar``.

import Foundation
import SwiftUI

struct RecordingCard: View {
    let recorder: HikeRecorder
    /// Asked when a recording that failed to save or cannot be read is to be
    /// thrown away, and what saves it again.
    let question: RecordingStopQuestion

    /// Reads only what moves a handful of times a session. What moves per fix
    /// is read by ``RecordingTrailLine`` and ``RecordingStatsSection``.
    var body: some View {
        VStack(alignment: .leading, spacing: StatCardMetrics.sectionSpacing) {
            RecordingTrailLine(stats: recorder.stats)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            // First under the trail, so that a failed save is in view at the
            // sheet's middle height.
            phaseContent
            // None of it is known of a recording that cannot be read.
            if !recorder.isJournalUnreadable {
                RecordingRecoveryNotice(recorder: recorder)
                RecordingConditionsNotice(recorder: recorder)
                RecordingStatsSection(recorder: recorder)
                RecordingSegmentSection(stats: recorder.stats)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The phases whose decision does not fit in the bar.
    @ViewBuilder private var phaseContent: some View {
        switch recorder.phase {
        case .failed(let failure):
            if recorder.canRetrySave {
                VStack(alignment: .leading, spacing: 12) {
                    Text(failure.errorDescription ?? String(localized: "The hike could not be saved."))
                        .font(.headline)
                    if let suggestion = failure.recoverySuggestion {
                        Text(suggestion)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Button("Retry Save") {
                        Task { await question.retrySave() }
                    }
                    .prominentGlassButtonStyle()
                    .accessibilityIdentifier("recording-retry-save")
                    discardButton
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else if recorder.isActive {
                discardButton
            } else {
                Button("Try Again") {
                    recorder.dismissFailure()
                }
                .prominentGlassButtonStyle()
                .frame(maxWidth: .infinity)
            }
        case .unreadableJournal(let discardRefused):
            unreadableContent(discardRefused: discardRefused)
        default:
            EmptyView()
        }
    }

    private func unreadableContent(discardRefused: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            unreadableExplanation
                .accessibilityIdentifier("recording-unreadable")
            if discardRefused {
                Text("The recording couldn’t be discarded. Try again later.")
                    .foregroundStyle(.red)
                    .accessibilityIdentifier("recording-discard-refused")
            }
            if recorder.storageIsDurable {
                Button("Try Again") { recorder.retryRecovery() }
                    .prominentGlassButtonStyle()
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("recording-read-again")
            }
            discardButton
        }
        .font(.subheadline)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Only a new launch reads it again where this one is on temporary storage:
    /// see ``HikeRecorder/retryRecovery()``.
    private var unreadableExplanation: Text {
        guard recorder.storageIsDurable else {
            return Text(
                """
                Your interrupted recording can’t be read right now. \
                Quit and reopen OpenHikes, or discard the recording to start a new one.
                """
            )
        }
        return Text(
            "Your interrupted recording can’t be read right now. Try again, or discard it to start a new one."
        )
    }

    private var discardButton: some View {
        Button("Discard Recording", role: .destructive) {
            question.confirmDiscard()
        }
        .glassButtonStyle()
        .frame(maxWidth: .infinity)
    }
}

/// What OpenStreetMap knows about the ground underfoot: the trail's name, its
/// grade and its surface.
///
/// Its own view because the match moves per fix, and reading it in
/// ``RecordingCard`` would put the whole card on that clock.
private struct RecordingTrailLine: View {
    private static let symbolName =
        "point.topleft.down.to.point.bottomright.curvepath"
    /// How far the line fades while the match behind it is being overtaken:
    /// out of date, but not disabled.
    private static let staleOpacity: CGFloat = 0.6

    let stats: RecordingStats

    var body: some View {
        if let trail = stats.currentTrail, !trail.isEmpty {
            Label(
                ([trail.name ?? String(localized: "On a mapped trail")] + trail.descriptors)
                    .joined(separator: " · "),
                systemImage: Self.symbolName
            )
            // Dimmed and never removed, so that the line does not blink: see
            // ``RecordingStats/isCurrentTrailStale``.
            .opacity(stats.isCurrentTrailStale ? Self.staleOpacity : 1)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityLabel(for: trail))
        } else if let dominantTrailName = stats.dominantTrailName {
            // Past tense: the live trail is cleared when matching stops, so
            // this is a walk that has finished.
            Text("Followed: \(dominantTrailName)")
        }
    }

    /// One sentence, because VoiceOver would speak the joined line's `·`.
    private func accessibilityLabel(for trail: RecordingTrailContext) -> String {
        let name = trail.name.map { String(localized: "On \($0)") } ?? String(localized: "On a mapped trail")
        guard !trail.descriptors.isEmpty else { return name }
        return "\(name). \(trail.descriptors.joined(separator: ", "))"
    }
}
