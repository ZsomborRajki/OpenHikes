//
//  WeatherSheetMoment.swift
//  OpenHikes
//
//  The one moment everything on the open weather sheet is drawn at.
//
//  The sky asks whether the sun is up and the *Daylight* card draws where it
//  is, so read apart they can put a night sky over a card with the sun up.
//
//  Only ``WeatherAtMoment`` and the sky's modifier read ``now``. Read in the
//  page's body, it would draw the whole sheet again at every tick.
//

import Foundation
import Observation
import SwiftUI

@Observable
final class WeatherSheetMoment {
    /// Nothing on the sheet that a hiker plans by is finer than a minute.
    static let tick: Duration = .seconds(60)

    private(set) var now: Date
    @ObservationIgnored private let clock: () -> Date
    @ObservationIgnored private let waitForTick: () async -> Void

    init(
        clock: @escaping () -> Date = { .now },
        waitForTick: @escaping () async -> Void = { try? await Task.sleep(for: WeatherSheetMoment.tick) }
    ) {
        self.clock = clock
        self.waitForTick = waitForTick
        now = clock()
    }

    /// Moves ``now`` on, at once and at every tick, until its task is
    /// cancelled.
    func run() async {
        while !Task.isCancelled {
            now = clock()
            await waitForTick()
        }
    }
}

/// The part of the sheet that depends on the time, and the only one a tick
/// draws again.
struct WeatherAtMoment<Content: View>: View {
    let moment: WeatherSheetMoment
    @ViewBuilder let content: (Date) -> Content

    var body: some View {
        content(moment.now)
    }
}

extension View {
    /// Keeps `moment` running while this view is on screen and the app is in
    /// front. Coming back to the app moves it on at once, and so does a new
    /// reading, taken at `reading`: just after midnight its days can all begin
    /// later than the last tick.
    func runsWeatherMoment(_ moment: WeatherSheetMoment, reading: Date?) -> some View {
        modifier(WeatherMomentRun(moment: moment, reading: reading))
    }
}

private struct WeatherMomentRun: ViewModifier {
    private struct Run: Equatable {
        let isActive: Bool
        let reading: Date?
    }

    let moment: WeatherSheetMoment
    let reading: Date?

    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content.task(id: Run(isActive: scenePhase == .active, reading: reading)) {
            guard scenePhase == .active else { return }
            await moment.run()
        }
    }
}
