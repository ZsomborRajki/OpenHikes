//
//  TrailDraftTracing.swift
//  OpenHikes
//
//  Drawing the route with a finger: whether the map is taking strokes, and
//  the one reader that finds the paths of the lines drawn
//  (``TrailDraft/heldLines``).
//
//  **One line at a time, in the order they were drawn**: a second line drawn
//  from the first is put onto its paths after the first has been.
//
//  **A line is read again if what it was read under has changed.** A graph
//  can take seconds to read, and an answer about hiking paths is no answer
//  for a route that has since become a drive.
//
//  ``isOn`` is read by the map's coordinator and by the hint's own leaf
//  (`TrailDraftFields.swift`), never by a screen's body.
//

import Foundation

@Observable
final class TrailDraftTracing {
    /// Whether a finger on the maker's map draws a line.
    private(set) var isOn = false

    @ObservationIgnored private let tracer: (any TrailStrokeTracing)?
    @ObservationIgnored private var reader: Task<Void, Never>?

    /// - Parameter tracer: what finds a stroke's paths. `nil` for a preview or
    ///   a suite, where every stroke is kept as the stops it passes.
    init(tracer: (any TrailStrokeTracing)? = nil) {
        self.tracer = tracer
    }

    /// The draw button's tap.
    func toggle() {
        isOn.toggle()
    }

    /// Stops taking strokes: what the maker closing does, so that the next
    /// opening pans.
    func turnOff() {
        isOn = false
    }

    /// Finds the paths of the lines `maker` holds, and of those drawn while it
    /// is at it.
    func readHeldLines(of maker: TrailDraftController) {
        guard reader == nil else { return }
        reader = Task { [weak self, weak maker, tracer] in
            while let line = maker?.draft.heldLines.first(where: { $0.found == nil }),
                  let alongPaths = maker?.tracesAlongPaths {
                let trace = await tracer?.trace(line.stroke, followingPaths: alongPaths) ?? .loose(line.stroke)
                guard !Task.isCancelled, let maker else { return }
                // Read under a mode or a switch that has changed since.
                guard maker.tracesAlongPaths == alongPaths else { continue }
                maker.receive(trace, forLine: line.id)
            }
            self?.reader = nil
        }
    }

    /// Stops reading. The lines stay held.
    func cancel() {
        reader?.cancel()
        reader = nil
    }
}
