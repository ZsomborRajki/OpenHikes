//
//  Fixture+RouteEdit.swift
//  OpenHikesTests
//
//  A hike's line replaced through *Edit Route*'s own save: where the suites
//  about what follows a route edit — the line a screen shows, the library's
//  totals, a saved map's claim — start from. Below it, what the suites about
//  *Edit Route* ask of its types and the app does not.
//

@testable import OpenHikes
import OpenHikesData
import SwiftData

extension Fixture {
    /// `line`, with no steps made on it, cut to `range`, as a save writes it
    /// over `current`.
    static func edited(
        _ line: [RouteCoordinate],
        keeping range: ClosedRange<Double>?,
        replacing current: [RouteCoordinate]
    ) -> EditedLine? {
        EditedLine(
            RouteSteps.applying([], to: line),
            steps: [],
            distances: RouteTrim.distances(along: line),
            cuts: EditedLine.Cuts(range: range),
            replacing: current
        )
    }

    /// Writes `line` over `hike`'s through ``RouteEditSave``, as the whole
    /// line redrawn in *Edit Route* is saved, and says whether it was.
    static func redraw(_ hike: Hike, as line: [RouteCoordinate], in context: ModelContext) -> Bool {
        guard let edited = edited(line, keeping: nil, replacing: hike.route) else { return false }
        return RouteEditSave.write(edited, to: hike, replacing: hike.route, in: context).isSaved
    }
}

extension RouteTrimSession {
    /// Opens on a hike with nothing but its line.
    func load(_ route: [RouteCoordinate]) async {
        await load(RouteEditSources(current: route))
    }

    /// *Save*, tapped on what the visit shows now.
    @discardableResult func save(to destination: Destination) async -> Bool {
        await save(to: destination, tappedOn: sourcesRevision)
    }
}

extension RouteEditSources {
    /// The whole line the editor opens on, as a session's load measures it.
    func openedLine() async throws -> RouteTrimLine {
        try await RouteTrimLine.measuring(self, under: edit?.assembly, steps: edit?.routeSteps ?? [])
    }
}

extension RouteEditOutcome {
    var isSaved: Bool {
        if case .saved = self { true } else { false }
    }
}

extension Hike {
    /// Whether *Revert to Original* has something to put back.
    var hasOriginalRoute: Bool { routeEdit?.original != nil }
}
