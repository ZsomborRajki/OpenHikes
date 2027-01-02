//
//  GPXTrackChoice.swift
//  OpenHikes
//
//  Which tracks of a multi-track file become hikes. Asked rather than imported
//  silently, because a region's download of forty walks is not forty hikes
//  anybody wanted in their library.
//
//  The import awaits the answer of ``ask(fileName:tracks:unplacedWaypoints:)``.
//  One question at a time, and a second waits its turn: two files opened
//  together import concurrently, and an answer of "none" is what deletes an
//  inbox copy (``HikeImportOutcome/discardsSourceCopy``), so ending the first
//  question when the second arrives would throw away a file the hiker never
//  saw.
//

import DequeModule
import Foundation
import Observation
import OpenHikesData
import OpenHikesShared
import SwiftUI

/// One track of the file, as the list shows it.
struct GPXTrackOption: Identifiable, Equatable {
    /// The track's place in the file, which is what the import is answered in.
    let id: Int
    let title: String
    let distanceMeters: Double
    let date: Date?
    let placeCount: Int
    var photographCount = 0
    var isChosen = true
}

@MainActor
@Observable
final class GPXTrackChoice {
    struct Question: Identifiable, Equatable {
        let id = UUID()
        let fileName: String
        var options: [GPXTrackOption]
        /// How many of the file's waypoints lie on none of its tracks and will
        /// not come with any of them (``GPXTrackSplit``).
        let unplacedWaypoints: Int

        var chosenCount: Int { options.count(where: \.isChosen) }

        /// How many places on the ticked tracks the import will leave out, past
        /// ``GPXImport/maximumPlaces``, and photographs, past
        /// ``GPXImport/maximumPhotographs``. Counted from the ticks, because the
        /// import spends the caps on the chosen tracks alone.
        var placesPastLimit: Int {
            let chosen = options.filter(\.isChosen)
            return max(0, chosen.map(\.placeCount).reduce(0, +) - GPXImport.maximumPlaces)
                + max(0, chosen.map(\.photographCount).reduce(0, +) - GPXImport.maximumPhotographs)
        }
    }

    private(set) var question: Question?
    @ObservationIgnored private var answer: CheckedContinuation<[Int], Never>?
    /// Whether a caller holds the turn, from the moment it asks until the hiker
    /// answers. Not ``question``, which is `nil` for a moment while the turn is
    /// handed on: a newcomer that saw only that would jump the queue.
    @ObservationIgnored private var isAsking = false
    /// The callers queued behind the one on screen, first come first asked.
    @ObservationIgnored private var waiting: Deque<CheckedContinuation<Void, Never>> = []

    /// How many questions are queued, for the suite, which has no other way to
    /// know a concurrent ask has reached the queue.
    var waitingCount: Int { waiting.count }

    /// Puts the tracks up and waits for the hiker: the indices to import, or
    /// empty for none.
    func ask(fileName: String, tracks: [GPXImport.Track], unplacedWaypoints: Int) async -> [Int] {
        if isAsking {
            // Resumed by ``answer(with:)`` with the turn already handed over.
            await withCheckedContinuation { waiting.append($0) }
        } else {
            isAsking = true
        }
        let options = tracks.enumerated().map { index, track in
            GPXTrackOption(
                id: index,
                title: HikeTitle.bounded(track.name) ?? String(localized: "Track \(index + 1)"),
                distanceMeters: track.distanceMeters,
                date: track.startTime,
                placeCount: track.numberedPlaces.count,
                photographCount: track.numberedPhotographs.count
            )
        }
        return await withCheckedContinuation { continuation in
            answer = continuation
            question = Question(fileName: fileName, options: options, unplacedWaypoints: unplacedWaypoints)
        }
    }

    func toggle(_ id: Int) {
        guard let index = question?.options.firstIndex(where: { $0.id == id }) else { return }
        question?.options[index].isChosen.toggle()
    }

    func confirm() {
        answer(with: question?.options.filter(\.isChosen).map(\.id) ?? [])
    }

    /// Cancel, or the sheet swiped away: none of them.
    func cancel() {
        answer(with: [])
    }

    /// Answers the question on screen and passes the turn on. Nothing to do
    /// with none up: a sheet's dismissal writing `nil` back after Import must
    /// not hand the turn on twice.
    private func answer(with chosen: [Int]) {
        guard let pending = answer else { return }
        question = nil
        answer = nil
        pending.resume(returning: chosen)
        if waiting.isEmpty {
            isAsking = false
        } else {
            waiting.removeFirst().resume()
        }
    }
}

extension View {
    /// Presents the track list whenever `choice` has a question. Apply it to
    /// the sheet's contents: see *Present modals from inside the sheet's
    /// contents* in `AGENTS.md`.
    func gpxTrackChoice(_ choice: GPXTrackChoice) -> some View {
        modifier(GPXTrackChoicePresenter(choice: choice))
    }
}

/// A modifier because that is a render boundary: the question is read here and
/// nowhere above.
private struct GPXTrackChoicePresenter: ViewModifier {
    let choice: GPXTrackChoice

    func body(content: Content) -> some View {
        content.sheet(
            item: Binding(
                get: { choice.question },
                set: { if $0 == nil { choice.cancel() } }
            )
        ) { _ in
            GPXTrackChoiceSheet(choice: choice)
        }
    }
}

struct GPXTrackChoiceSheet: View {
    let choice: GPXTrackChoice

    var body: some View {
        NavigationStack {
            List {
                if let question = choice.question {
                    Section {
                        ForEach(question.options) { option in
                            GPXTrackOptionRow(option: option) { choice.toggle(option.id) }
                        }
                    } header: {
                        Text("Each track becomes a hike of its own.")
                    } footer: {
                        let note = Self.leftOutNote(
                            offTrack: question.unplacedWaypoints,
                            pastPlaceLimit: question.placesPastLimit
                        )
                        if !note.isEmpty {
                            Text(note)
                        }
                    }
                }
            }
            .navigationTitle(choice.question?.fileName ?? "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    RoleButton(.cancel) { choice.cancel() }
                        .accessibilityIdentifier("gpx-track-choice-cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(Self.importTitle(choice.question?.chosenCount ?? 0)) { choice.confirm() }
                        .disabled((choice.question?.chosenCount ?? 0) == 0)
                        .accessibilityIdentifier("gpx-track-choice-import")
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    static func importTitle(_ count: Int) -> String {
        String(localized: "Import \(count) Hikes")
    }

    /// What the footer says of the waypoints that won’t be imported, or nothing
    /// when there are none. Two sentences, because a place past the cap does
    /// lie on a ticked track. Whole sentences, each a plural variation in the
    /// catalog, so that a translator can move the count.
    static func leftOutNote(offTrack: Int, pastPlaceLimit: Int) -> String {
        var sentences: [String] = []
        if offTrack > 0 {
            sentences.append(
                String(localized: "\(offTrack) waypoints lie on none of these tracks and won’t be imported.")
            )
        }
        if pastPlaceLimit > 0 {
            sentences.append(
                String(
                    localized: """
                        \(pastPlaceLimit) more places lie on these tracks but won’t be imported, \
                        because one file can bring only so many.
                        """
                )
            )
        }
        return sentences.joined(separator: " ")
    }
}

/// A row of its own so a tick redraws one row, not the list.
private struct GPXTrackOptionRow: View {
    let option: GPXTrackOption
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 12) {
                Image(systemName: option.isChosen ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(option.isChosen ? Color.accentColor : .secondary)
                    .imageScale(.large)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(option.title)
                        .foregroundStyle(.primary)
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(option.title)
        .accessibilityValue(spokenDetail)
        .accessibilityAddTraits(option.isChosen ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("gpx-track-\(option.id)")
    }

    private var day: String? { option.date?.formatted(date: .abbreviated, time: .omitted) }

    private var detail: String {
        [HikeFormat.length(option.distanceMeters), day].compactMap(\.self).joined(separator: " · ")
    }

    private var spokenDetail: String {
        [HikeFormat.spokenLength(option.distanceMeters), day].compactMap(\.self).joined(separator: ", ")
    }
}
