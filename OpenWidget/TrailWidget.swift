//
//  TrailWidget.swift
//  OpenWidget
//
//  The Trail widget: its timeline provider, its entry, and the choice between
//  the trail (`TrailWidgetTrailContent.swift`) and a live recording
//  (`TrailWidgetRecordingContent.swift`). Everything drawn comes from
//  `SharedStore`. During a recording the provider may also ask for one coarse
//  location anchor (*The widget and the Live Activity* in AGENTS.md).
//

import AppIntents
import CoreLocation
import OpenHikesShared
import RelevanceKit
import SwiftUI
import WidgetKit

struct TrailWidgetEntry: TimelineEntry {
    /// `var`, as ``subject`` is, for ``advanced(to:)`` alone, which moves a copy
    /// forward.
    var date: Date
    private(set) var subject: Subject
    /// The map images the app rendered for the trail. Only the manifest, so that
    /// an entry never holds a decoded bitmap.
    var basemaps: TrailBasemapSet?
    /// The app's last temperature, if it is about what this entry draws and not
    /// expired.
    ///
    /// There is one reading, about wherever the badge points, and every placed
    /// widget reads it. So it is kept only beside what it describes
    /// (``SharedWeatherReading/Subject``), and a widget pinned to another trail
    /// draws none: its corner has no room to name the place.
    var weather: SharedWeatherReading?

    /// What the widget shows, settled once in ``init``. Whatever draws an entry
    /// switches over it and asks nothing about the order again.
    enum Subject: Equatable {
        case empty
        case recording(SharedRecordingSnapshot)
        case trail(SharedTrailSnapshot)
        /// Set to a trail the app has filed nothing for.
        case unloaded
    }

    var snapshot: SharedTrailSnapshot? {
        if case let .trail(snapshot) = subject { snapshot } else { nil }
    }

    var recordingSnapshot: SharedRecordingSnapshot? {
        if case let .recording(recording) = subject { recording } else { nil }
    }

    /// Pairs a stored snapshot with the basemaps rendered for its hike, and
    /// settles which subject the widget shows.
    ///
    /// **A live recording outranks the selected trail and takes the whole
    /// widget**, a paused one too (*Settled decisions* in AGENTS.md; *The app*
    /// there names the other places that hold the rule and have to agree). Two
    /// questions sound like this one and have answers of their own:
    ///
    /// - *Whether it is worth spending on*: only while it is capturing fixes
    ///   (`TrailWidgetProvider.nextReload(after:recording:weatherExpiresAt:)` and
    ///   `relevance()`).
    /// - *What the Control Center button does*: `HikeRecordingControlState`.
    ///
    /// Nothing here writes, so the trail is back, with its basemaps, at the first
    /// timeline after the recording is cleared.
    ///
    /// - Parameter isPinned: whether the widget is set to a trail of its own,
    ///   which words what it says with nothing to draw.
    init(
        date: Date,
        snapshot: SharedTrailSnapshot?,
        recordingSnapshot: SharedRecordingSnapshot? = nil,
        isPinned: Bool = false
    ) {
        self.date = date
        subject = if let recordingSnapshot {
            .recording(recordingSnapshot)
        } else if let snapshot {
            .trail(snapshot)
        } else {
            isPinned ? .unloaded : .empty
        }
        if case let .trail(trail) = subject {
            basemaps = SharedStore.loadBasemapSet(for: trail.hikeID)
        }
        // Dropped here and not at the draw, so that a test can ask the entry.
        weather = SharedStore.loadWeatherReading().flatMap { reading in
            guard !reading.isExpired(asOf: date) else { return nil }
            let isAboutWhatIsDrawn = switch subject {
            case .recording: reading.isAboutHiker
            case let .trail(trail): reading.isAbout(trail: trail.hikeID)
            case .empty, .unloaded: false
            }
            return isAboutWhatIsDrawn ? reading : nil
        }
    }

    /// This entry at `date`: without the temperature once it has expired by
    /// then, without the hiker once their position is too old, and dated so that a
    /// walk's arrival is read at `date`.
    ///
    /// This is what takes them away on time. A reload is only a request, which
    /// WidgetKit defers for a widget over its budget or in Low Power Mode, and an
    /// entry already in the timeline needs no permission.
    func advanced(to date: Date) -> Self {
        var later = self
        later.date = date
        if let expiry = weather?.expiresAt, expiry <= date { later.weather = nil }
        if case let .trail(trail) = subject { later.subject = .trail(trail.droppingOldPosition(at: date)) }
        return later
    }

    /// Where tapping the widget goes: `nil` with nothing to open, and the app
    /// just launches.
    var deepLinkURL: URL? {
        switch subject {
        case .recording: TrailWidgetDeepLink.recordingURL()
        case let .trail(trail): TrailWidgetDeepLink.url(hikeID: trail.hikeID)
        case .empty, .unloaded: nil
        }
    }
}

nonisolated enum WidgetRecordingFixPolicy {
    static let maximumAge: TimeInterval = 5 * 60
    static let maximumHorizontalAccuracy: CLLocationAccuracy = 200

    static func accepts(_ location: CLLocation, now: Date) -> Bool {
        let age = now.timeIntervalSince(location.timestamp)
        return age >= 0
            && age <= maximumAge
            && location.horizontalAccuracy >= 0
            && location.horizontalAccuracy <= maximumHorizontalAccuracy
            && Mercator.isRepresentable(
                latitude: location.coordinate.latitude,
                longitude: location.coordinate.longitude
            )
    }

    /// The height an accepted anchor carries, or `nil` to send its position
    /// without one. ``AltitudePolicy``'s rule, because the phone merges the anchor
    /// into a recording whose own heights are held to it.
    static func elevation(of location: CLLocation) -> CLLocationDistance? {
        AltitudePolicy.trustedAltitude(location.altitude, verticalAccuracy: location.verticalAccuracy)
    }
}

struct TrailWidgetProvider: AppIntentTimelineProvider {
    /// How far ahead the timeline schedules a reload nobody asked for. The app's
    /// own `reloadTimelines` calls keep the widget fresh, and this is for one that
    /// was missed. It costs four reloads a day of the system's budget.
    static let safetyNetInterval: TimeInterval = 6 * 3600
    static let recordingRefreshInterval: TimeInterval = 20 * 60

    /// Which stand-in the gallery draws. Trail is chosen for its map, which a
    /// trail nobody is walking shows best, and Trail Stats for its figures, most
    /// of which exist only during a walk.
    enum Gallery {
        case trail
        case walk
    }

    var gallery: Gallery = .trail

    func placeholder(in context: Context) -> TrailWidgetEntry {
        galleryEntry()
    }

    /// Also what is drawn under the redaction. It reads no store: a hiker
    /// choosing a widget has selected nothing yet.
    func galleryEntry() -> TrailWidgetEntry {
        switch gallery {
        case .trail: Self.placeholderEntry()
        case .walk: Self.walkedPlaceholderEntry()
        }
    }

    /// `async` only for the protocol: both answers are in memory.
    func snapshot(
        for configuration: TrailWidgetConfiguration,
        in context: Context
    ) async -> TrailWidgetEntry { // swiftlint:disable:this async_without_await
        context.isPreview
            ? galleryEntry()
            : Self.currentEntry(pinnedTo: configuration.hike?.id)
    }

    /// Every decision is ``timeline(reading:sampling:)``'s.
    func timeline(
        for configuration: TrailWidgetConfiguration,
        in context: Context
    ) async -> Timeline<TrailWidgetEntry> {
        let pinned = configuration.hike?.id
        return await Self.timeline(
            reading: { Self.currentEntry(pinnedTo: pinned) },
            sampling: { sessionID in await WidgetRecordingLocationSampler.shared.fix(for: sessionID) }
        )
    }

    /// The timeline from one read of the App Group, or from a second one when a
    /// recording's location sample made the provider wait.
    ///
    /// The second read is for whatever the app wrote during the wait (a pause, a
    /// stop, a newer snapshot), and dates the timeline from after it. It is not
    /// for the fix, which the widget never reads back: the app merges it and
    /// publishes again. A timeline is owed whether or not the sample got one.
    ///
    /// Takes the read and the sample, because `timeline(for:in:)` needs a
    /// `Context` no test can build.
    ///
    /// - Parameter sample: asks for a location anchor for the session, and
    ///   answers whether it issued a request and waited for it.
    static func timeline(
        reading read: () -> TrailWidgetEntry,
        sampling sample: (UUID) async -> Bool
    ) async -> Timeline<TrailWidgetEntry> {
        let entry = read()
        guard let recording = entry.recordingSnapshot, recording.isCapturingFixes,
              await sample(recording.sessionID) else {
            return timeline(from: entry)
        }
        return timeline(from: read())
    }

    /// What the Smart Stack ranks this widget by: `.fitness(.workoutActive)` while
    /// a recording captures fixes, and nothing otherwise. A trail that is only
    /// selected is no reason to promote a widget, and one promoted for nothing is
    /// one the hiker removes.
    func relevance() async -> WidgetRelevance<TrailWidgetConfiguration> { // swiftlint:disable:this async_without_await
        guard SharedStore.loadRecording()?.isCapturingFixes == true else {
            return WidgetRelevance([])
        }
        return WidgetRelevance([
            WidgetRelevanceAttribute(
                configuration: TrailWidgetConfiguration(),
                context: .fitness(.workoutActive)
            ),
        ])
    }

    // The functions below take the date and are apart from the protocol's
    // methods, because `TimelineProviderContext` has no initializer outside
    // WidgetKit, so these are what a test can reach.

    /// Whatever the app most recently wrote.
    ///
    /// - Parameter pinnedHikeID: the trail this widget was configured for, or
    ///   `nil` to follow the app's selection, which is what a widget placed before
    ///   there was a choice decodes as.
    ///
    /// **A pinned widget whose trail has no snapshot says so**, and does not draw
    /// the selected trail, which would be a different hike from the one its
    /// settings name. A recording is read whatever is pinned: a pin is
    /// no exemption from ``TrailWidgetEntry/init``'s rule.
    static func currentEntry(
        date: Date = .now,
        pinnedTo pinnedHikeID: UUID? = nil
    ) -> TrailWidgetEntry {
        TrailWidgetEntry(
            date: date,
            snapshot: pinnedHikeID.map(SharedStore.loadTrailSnapshot(for:)) ?? SharedStore.load(),
            recordingSnapshot: SharedStore.loadRecording(),
            isPinned: pinnedHikeID != nil
        )
        // To its own date, for a position that is too old already.
        .advanced(to: date)
    }

    /// The gallery entry and the redacted placeholder, with the basemaps shipped
    /// in the asset catalog (``TrailWidgetPlaceholderBasemaps``). They are
    /// assigned afterwards, so that ``TrailWidgetEntry/init`` goes on pairing
    /// stored snapshots with stored images only.
    static func placeholderEntry(date: Date = .now) -> TrailWidgetEntry {
        entry(for: placeholderSnapshot, date: date)
    }

    /// The same trail, part-walked: the chips, the bottom line and the hiker on
    /// the ribbon at once. No placeholder draws a temperature, because no reading
    /// is about a trail that does not exist.
    static func followedPlaceholderEntry(date: Date = .now) -> TrailWidgetEntry {
        entry(for: followedPlaceholderSnapshot, date: date)
    }

    /// The same trail during a walk along it, in which the Trail Stats widget
    /// draws every figure it has.
    static func walkedPlaceholderEntry(date: Date = .now) -> TrailWidgetEntry {
        entry(for: walkedPlaceholderSnapshot, date: date)
    }

    private static func entry(
        for snapshot: SharedTrailSnapshot,
        date: Date
    ) -> TrailWidgetEntry {
        var entry = TrailWidgetEntry(date: date, snapshot: snapshot)
        entry.basemaps = TrailWidgetPlaceholderBasemaps.set
        return entry
    }

    /// `entry`, and the same entry again at each moment something it draws stops
    /// being true: when the temperature expires, when the hiker's position is too
    /// old, and when a walk's arrival time has come. The next reload can be six
    /// hours away, and "arrive about 16:40" would stand until then.
    static func timeline(from entry: TrailWidgetEntry) -> Timeline<TrailWidgetEntry> {
        let date = entry.date
        let expiry = entry.weather?.expiresAt
        let tooOld = entry.snapshot?.positionExpiresAt
        // An arrival later than that has gone with the position by then.
        let arrival = [entry.snapshot?.arrival, tooOld].compactMap(\.self).min()
        let changes = Set([expiry, tooOld, arrival].compactMap(\.self).filter { $0 > date })
        let entries = [entry] + changes.sorted().map(entry.advanced(to:))
        return Timeline(
            entries: entries,
            policy: .after(
                nextReload(
                    after: date,
                    recording:
                        entry.recordingSnapshot?.isCapturingFixes == true,
                    weatherExpiresAt: expiry
                )
            )
        )
    }

    /// When this timeline asks to be rebuilt.
    ///
    /// - Parameter weatherExpiresAt: when the drawn temperature expires. The
    ///   reload is for a newer reading, because the app saves one that shows the
    ///   same number without asking for a redraw. It only ever moves the date
    ///   *earlier*.
    static func nextReload(
        after date: Date,
        recording: Bool = false,
        weatherExpiresAt: Date? = nil
    ) -> Date {
        let scheduled = date.addingTimeInterval(recording ? recordingRefreshInterval : safetyNetInterval)
        guard let weatherExpiresAt, weatherExpiresAt > date else { return scheduled }
        return min(scheduled, weatherExpiresAt)
    }

    @MainActor
    private final class WidgetRecordingLocationSampler: NSObject,
        CLLocationManagerDelegate {
        static let shared = WidgetRecordingLocationSampler()
        private static let minimumSamplingInterval: TimeInterval = 15 * 60

        private let manager = CLLocationManager()
        private var waiting: (sessionID: UUID, continuation: CheckedContinuation<Void, Never>)?
        private var timeoutTask: Task<Void, Never>?

        override private init() {
            super.init()
            manager.delegate = self
            manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        }

        /// Whether a location request was made and waited for. `false`, at once, for
        /// one already in flight, a location the widget is not allowed, or a sample
        /// already taken for this recording in the last fifteen minutes.
        ///
        /// The claim comes last, because taking it spends those fifteen minutes.
        /// Cancelling the caller does not end the wait: a fix, an error or the
        /// timeout does.
        func fix(for sessionID: UUID) async -> Bool {
            guard waiting == nil,
                  manager.isAuthorizedForWidgetUpdates,
                  [.authorizedAlways, .authorizedWhenInUse].contains(manager.authorizationStatus),
                  (try? SharedStore.claimRecordingWidgetSample(
                      sessionID: sessionID,
                      minimumInterval: Self.minimumSamplingInterval
                  )) == true
            else { return false }

            await withCheckedContinuation { continuation in
                waiting = (sessionID, continuation)
                manager.requestLocation()
                timeoutTask = Task { [weak self] in
                    do {
                        try await Task.sleep(for: .seconds(8))
                    } catch { return }
                    self?.finish()
                }
            }
            return true
        }

        nonisolated func locationManager(
            _ manager: CLLocationManager,
            didUpdateLocations locations: [CLLocation]
        ) {
            let now = Date()
            let location = locations
                .filter { $0.timestamp <= now }
                .max { $0.timestamp < $1.timestamp }
            Task { @MainActor [weak self] in
                self?.finish(with: location, now: now)
            }
        }

        nonisolated func locationManager(
            _ manager: CLLocationManager,
            didFailWithError error: Error
        ) {
            Task { @MainActor [weak self] in
                self?.finish()
            }
        }

        private func finish(
            with location: CLLocation? = nil,
            now: Date = Date()
        ) {
            // Taken out before it is resumed, so a fix, an error and the
            // timeout that race for one request resume it once between them.
            guard let (sessionID, continuation) = waiting else { return }
            waiting = nil
            timeoutTask?.cancel()
            timeoutTask = nil
            defer { continuation.resume() }

            if let location,
               let recording = SharedStore.loadRecording(),
               recording.sessionID == sessionID,
               recording.isCapturingFixes,
               WidgetRecordingFixPolicy.accepts(
                   location,
                   now: now
               ) {
                _ = try? SharedStore.appendPendingRecordingFix(
                    SharedRecordingFix(
                        sessionID: sessionID,
                        latitude: location.coordinate.latitude,
                        longitude: location.coordinate.longitude,
                        timestamp: location.timestamp,
                        horizontalAccuracy: location.horizontalAccuracy,
                        elevation: WidgetRecordingFixPolicy.elevation(of: location),
                        course: location.course >= 0 ? location.course : nil,
                        speed: location.speed >= 0 ? location.speed : nil
                    )
                )
            }
        }
    }
}

struct TrailWidgetEntryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: TrailWidgetEntry

    var body: some View {
        content
            .widgetURL(entry.deepLinkURL)
    }

    /// **Every branch declares a container background, even an empty one.**
    /// WidgetKit checks each rendered view, and replaces one without it by the
    /// system's "Please adopt containerBackground API" card.
    @ViewBuilder private var content: some View {
        switch family {
        case .accessoryCircular, .accessoryRectangular, .accessoryInline:
            accessoryContent
                .containerBackground(for: .widget) { Color.clear }
        default: systemContent
        }
    }

    @ViewBuilder private var accessoryContent: some View {
        switch family {
        case .accessoryCircular: AccessoryCircularContent(subject: entry.subject)
        case .accessoryRectangular: AccessoryRectangularContent(subject: entry.subject)
        default: AccessoryInlineContent(subject: entry.subject)
        }
    }

    @ViewBuilder private var systemContent: some View {
        switch entry.subject {
        case let .recording(recording):
            RecordingWidgetContent(
                snapshot: recording,
                weather: entry.weather,
                family: family
            )
        case let .trail(trail):
            TrailWidgetContent(
                snapshot: trail,
                basemaps: entry.basemaps,
                weather: entry.weather,
                family: family,
                now: entry.date
            )
        case .empty: TrailWidgetEmptyState(isPinned: false)
        case .unloaded: TrailWidgetEmptyState(isPinned: true)
        }
    }
}

struct TrailWidget: Widget {
    /// The Home Screen sizes, and the only ones with a ``TrailWidgetLayout``.
    ///
    /// `.systemExtraLarge`, which only an iPad has, is absent: its map would be
    /// the wide basemap drawn at nearly twice the size it was rendered at
    /// (`TrailBasemapVariant`).
    static let systemFamilies: [WidgetFamily] = [.systemSmall, .systemMedium, .systemLarge]

    /// The Lock Screen sizes, drawn by `TrailWidgetAccessories.swift` with no map
    /// and no chips.
    static let accessoryFamilies: [WidgetFamily] = [
        .accessoryCircular,
        .accessoryRectangular,
        .accessoryInline,
    ]

    static let supportedFamilies: [WidgetFamily] = systemFamilies + accessoryFamilies

    var body: some WidgetConfiguration {
        // The kind must not change: placed widgets are found by it.
        AppIntentConfiguration(
            kind: TrailWidgetKind.id,
            intent: TrailWidgetConfiguration.self,
            provider: TrailWidgetProvider()
        ) { entry in
            TrailWidgetEntryView(entry: entry)
        }
        .configurationDisplayName("Trail")
        .description("Shows your selected trail or a hike currently being recorded.")
        .supportedFamilies(Self.supportedFamilies)
    }
}

#Preview(as: .systemSmall) {
    TrailWidget()
} timeline: {
    TrailWidgetProvider.followedPlaceholderEntry()
    TrailWidgetProvider.placeholderEntry()
    TrailWidgetEntry(
        date: .now,
        snapshot: nil,
        recordingSnapshot: SharedRecordingSnapshot(
            sessionID: UUID(),
            startedAt: .now.addingTimeInterval(-1200),
            distanceMeters: 1400,
            pointCount: 320,
            polyline: TrailWidgetProvider.placeholderSnapshot.polyline,
            elevationGainMeters: 180,
            averageSpeedMetersPerSecond: 1.2
        )
    )
    TrailWidgetEntry(date: .now, snapshot: nil)
}

#Preview("Following a trail", as: .systemMedium) {
    TrailWidget()
} timeline: {
    TrailWidgetProvider.followedPlaceholderEntry()
}

#Preview("Following a trail", as: .systemLarge) {
    TrailWidget()
} timeline: {
    TrailWidgetProvider.followedPlaceholderEntry()
}

#Preview("Lock Screen, circular", as: .accessoryCircular) {
    TrailWidget()
} timeline: {
    TrailWidgetProvider.followedPlaceholderEntry()
    TrailWidgetProvider.placeholderEntry()
    TrailWidgetEntry(date: .now, snapshot: nil)
}

#Preview("Lock Screen, rectangular", as: .accessoryRectangular) {
    TrailWidget()
} timeline: {
    TrailWidgetProvider.followedPlaceholderEntry()
    TrailWidgetEntry(date: .now, snapshot: nil)
}

#Preview("Lock Screen, inline", as: .accessoryInline) {
    TrailWidget()
} timeline: {
    TrailWidgetProvider.followedPlaceholderEntry()
    TrailWidgetEntry(date: .now, snapshot: nil)
}
