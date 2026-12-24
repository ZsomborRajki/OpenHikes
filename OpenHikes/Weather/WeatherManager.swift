//
//  WeatherManager.swift
//  OpenHikes
//
//  The reading a ``WeatherSubject`` has, what the badge draws of it, and the
//  mappings from WeatherKit's current, hourly and daily types.
//
//  What is published is a state and not an optional reading, so that a
//  forecast that could not be had is drawn as one, and never as nothing.
//
//  Readings are kept per subject, as ``WeatherRequestState`` keeps their
//  freshness. Without the reading, a subject it calls fresh would be neither
//  drawn nor asked about.
//

import CoreLocation
import Foundation
import Observation
import OpenHikesData
import OrderedCollections
import os
import WeatherKit

/// A reading, in values of our own: WeatherKit's types have no public
/// initializer, so a preview, a suite or a UI-testing launch could not make
/// one.
///
/// ``WeatherReadingStore`` keeps this value and every one inside it under
/// their property names, so a renamed property is a reading fetched again, no
/// more. Not so an optional one: a stored reading without its key restores as
/// `nil`, which claims a fact about the weather that no response said.
nonisolated struct WeatherSnapshot: Codable, Equatable, Sendable {
    let symbolName: String
    let temperature: Measurement<UnitTemperature>
    let conditionDescription: String
    /// When WeatherKit took the reading, by its own `metadata.date`. It
    /// answers from a cache, so the time a response arrives says nothing about
    /// its age.
    let capturedAt: Date
    let conditions: WeatherConditions
    /// Empty when WeatherKit has no hourly forecast for the place.
    let hourly: [WeatherHourSummary]
    /// The week, beginning with the day the reading was taken on. In an old
    /// reading that day is over, so what is read of the week is cut again
    /// (``WeatherDaySummary/upcoming(in:asOf:calendar:)``).
    ///
    /// Empty when WeatherKit has no daily forecast for the place, or none that
    /// reaches the reading.
    let days: [WeatherDaySummary]
    let alerts: WeatherAlerts

    /// Alerts default to ``WeatherAlerts/unavailable``, which claims nothing:
    /// a reading that leaves them out must never pass for an all-clear.
    init(
        symbolName: String,
        temperature: Measurement<UnitTemperature>,
        conditionDescription: String,
        capturedAt: Date,
        conditions: WeatherConditions,
        hourly: [WeatherHourSummary] = [],
        days: [WeatherDaySummary] = [],
        alerts: WeatherAlerts = .unavailable
    ) {
        self.symbolName = symbolName
        self.temperature = temperature
        self.conditionDescription = conditionDescription
        self.capturedAt = capturedAt
        self.conditions = conditions
        self.hourly = hourly
        self.days = days
        self.alerts = alerts
    }

    init(
        _ weather: CurrentWeather,
        hourly: [WeatherHourSummary],
        days: [WeatherDaySummary],
        alerts: WeatherAlerts
    ) {
        self.init(
            symbolName: weather.symbolName,
            temperature: weather.temperature,
            conditionDescription: weather.condition.description,
            capturedAt: weather.metadata.date,
            conditions: WeatherConditions(weather),
            hourly: hourly,
            days: days,
            alerts: alerts
        )
    }
}

extension WeatherHourSummary {
    /// The hours from the one in progress on, by
    /// ``WeatherHourSummary/upcoming(in:asOf:)``, as of the reading's own
    /// ``WeatherSnapshot/capturedAt``.
    ///
    /// Cut to ``WeatherHourlyPolicy/horizon`` here and not at the screen,
    /// because all that is kept is written to `UserDefaults` with every
    /// reading, and WeatherKit sends days of hours.
    nonisolated static func summaries(
        from forecast: Forecast<HourWeather>,
        notBefore start: Date
    ) -> [Self] {
        let strip = forecast.map { hour in
            Self(
                date: hour.date,
                symbolName: hour.symbolName,
                temperature: hour.temperature,
                precipitationChance: hour.precipitationChance
            )
        }
        return Array(upcoming(in: strip, asOf: start).prefix(WeatherHourlyPolicy.horizon))
    }
}

extension WeatherDaySummary {
    /// The days from the one in progress on, by
    /// ``WeatherDaySummary/upcoming(in:asOf:calendar:)``, cut to
    /// ``WeatherDailyPolicy/horizon`` for the reason the hours are.
    nonisolated static func summaries(
        from forecast: Forecast<DayWeather>,
        notBefore start: Date,
        calendar: Calendar = .autoupdatingCurrent
    ) -> [Self] {
        let week = forecast.map { day in
            Self(
                date: day.date,
                symbolName: day.symbolName,
                highTemperature: day.highTemperature,
                lowTemperature: day.lowTemperature,
                precipitationChance: day.precipitationChance,
                sunrise: day.sun.sunrise,
                sunset: day.sun.sunset,
                civilDusk: day.sun.civilDusk
            )
        }
        return Array(
            upcoming(in: week, asOf: start, calendar: calendar)
                .prefix(WeatherDailyPolicy.horizon)
        )
    }
}

extension WeatherConditions {
    /// Here rather than beside the type, whose file imports no WeatherKit.
    nonisolated init(_ weather: CurrentWeather) {
        self.init(
            apparentTemperature: weather.apparentTemperature,
            dewPoint: weather.dewPoint,
            humidity: weather.humidity,
            cloudCover: weather.cloudCover,
            pressure: weather.pressure,
            uvIndex: WeatherUVIndex(
                value: weather.uvIndex.value,
                category: WeatherUVCategory(weather.uvIndex.category)
            ),
            visibility: weather.visibility,
            // WeatherKit sends a depth per hour as a speed. Converted rather
            // than read off `.value`, so it is right whatever unit the speed
            // is in.
            precipitationIntensity: Measurement(
                value: weather.precipitationIntensity
                    .converted(to: .kilometersPerHour).value * Self.millimetersPerKilometer,
                unit: .millimeters
            ),
            wind: WeatherWind(
                speed: weather.wind.speed,
                direction: weather.wind.direction,
                gust: weather.wind.gust
            )
        )
    }

    nonisolated private static let millimetersPerKilometer: Double = 1_000_000
}

extension WeatherUVCategory {
    /// A band this build does not know reads as ``extreme``: too high a
    /// warning costs a hiker less than too low a one.
    nonisolated init(_ category: UVIndex.ExposureCategory) {
        switch category {
        case .low: self = .low
        case .moderate: self = .moderate
        case .high: self = .high
        case .veryHigh: self = .veryHigh
        case .extreme: self = .extreme
        @unknown default: self = .extreme
        }
    }
}

/// What the badge draws. Only ``idle``, where nothing has been focused yet,
/// draws nothing.
nonisolated enum WeatherBadgeState: Equatable, Sendable {
    case idle
    case loading(WeatherSubject)
    case reading(WeatherSnapshot, subject: WeatherSubject)
    /// A subject the app has, and a forecast it could not get for it.
    case unavailable(WeatherSubject)

    var subject: WeatherSubject? {
        switch self {
        case .idle: nil
        case .loading(let subject): subject
        case .reading(_, let subject): subject
        case .unavailable(let subject): subject
        }
    }

    var snapshot: WeatherSnapshot? {
        guard case .reading(let snapshot, _) = self else { return nil }
        return snapshot
    }
}

@Observable
final class WeatherManager {
    @ObservationIgnored private static let logger = Logger(
        subsystem: "OpenHikes",
        category: "Weather"
    )

    /// What the badge draws. Assigned only by ``publish(_:)``, which keeps the
    /// widget's temperature the same as this one.
    private(set) var state: WeatherBadgeState = .idle

    /// The reading on screen, if there is one.
    var current: WeatherSnapshot? { state.snapshot }

    /// Readings by ``WeatherSubject/key``, least- to most-recently used, each
    /// with the subject it was requested for. A focus that moves must not move
    /// the forecast's source: the walk's dusk is measured against it.
    ///
    /// The limit and the order are ``WeatherRequestState``'s, so a subject
    /// keeps its reading for as long as its request history.
    @ObservationIgnored private var cache: OrderedDictionary<String, StoredWeatherReading> = [:]

    @ObservationIgnored private let readings: any WeatherReadingFetching
    /// `nil` for a launch that must not post a banner, as every test launch
    /// is.
    @ObservationIgnored private let notifier: (any MovementReminderNotifying)?
    /// A watch per subject, because an alert said over one ridge is news over
    /// another. Bounded as ``cache`` is.
    @ObservationIgnored private var alertWatches: OrderedDictionary<String, WeatherAlertWatch> = [:]
    @ObservationIgnored private let store: WeatherReadingStore?
    @ObservationIgnored private let widgetPublisher: WeatherWidgetPublisher
    /// The widget's writes (``publish(_:)``). Never cancelled, so the widget
    /// is not left with a write that was abandoned.
    private let widgetPublishes = TaskChain()
    /// `nil` for a launch that must not reach the network. A trail's sheet is
    /// then headed with the hike's name.
    @ObservationIgnored private let placeNames: (any WeatherPlaceNaming)?

    /// What the geocoder said, by ``WeatherSubject/key``, with the subject of
    /// the reading it was asked about. Under ``cache``'s limit, and never
    /// expiring, since a city does not.
    ///
    /// A trail's key outlives its place: its coordinate follows the hiker
    /// (``WeatherFocus/hikerMoved(to:)``), so its forecast can come to be
    /// another town's, in another zone. An answer stands only while it is
    /// about the reading on the badge (``readingSource(of:)``).
    ///
    /// Observed, because the sheet draws its title before the geocode lands.
    private var places: OrderedDictionary<String, KnownPlace> = [:]

    private typealias KnownPlace = (source: WeatherSubject, place: WeatherPlaceDescription)

    /// The city the current reading is for, or `nil` to use the subject's own
    /// name.
    var cityName: String? {
        currentPlace?.cityName
    }

    /// The zone the current reading's hours and days belong to, or `nil` when
    /// it is the reader's own or not known yet (``WeatherPlaceNaming``).
    var forecastTimeZone: TimeZone? {
        currentPlace?.timeZone
    }

    private var currentPlace: WeatherPlaceDescription? {
        state.subject.flatMap { knownPlace(for: $0)?.place }
    }

    /// What the detail sheet's lookup is keyed on (``WeatherPlaceQuestion``),
    /// or `nil` with nothing to ask.
    ///
    /// The source is ``cache``'s alone, never ``readingSource(of:)``'s
    /// fallback to the badge's subject: a trail's follows the hiker, and until
    /// its first reading landed every step would be a geocode.
    var placeQuestion: WeatherPlaceQuestion? {
        guard let subject = state.subject else { return nil }
        if case .me = subject { return nil }
        return WeatherPlaceQuestion(subjectKey: subject.key, readingSource: cache[subject.key]?.subject)
    }

    /// The subject `subject`'s reading was requested for, or `subject` itself
    /// before there is a reading. While the focus follows the hiker the two
    /// differ until the next fetch lands.
    private func readingSource(of subject: WeatherSubject) -> WeatherSubject {
        cache[subject.key]?.subject ?? subject
    }

    /// What the geocoder said about where `subject`'s reading is from.
    private func knownPlace(for subject: WeatherSubject) -> KnownPlace? {
        guard let known = places[subject.key], known.source == readingSource(of: subject) else { return nil }
        return known
    }

    /// Not `state`: a launch that focuses before the restore has a badge that
    /// is no longer idle, and the restore must still run only once.
    @ObservationIgnored private var hasRestored = false

    /// Reads nothing: this runs before the first frame, and decoding the
    /// stored reading here cost it 18 to 27 ms. See ``restoreLastReading()``.
    init(
        store: WeatherReadingStore? = nil,
        placeNames: (any WeatherPlaceNaming)? = nil,
        notifier: (any MovementReminderNotifying)? = nil,
        widgetPublisher: WeatherWidgetPublisher = .system,
        readings: any WeatherReadingFetching = WeatherKitReadings()
    ) {
        self.store = store
        self.placeNames = placeNames
        self.notifier = notifier
        self.widgetPublisher = widgetPublisher
        self.readings = readings
    }

    /// Looks up the city and the time zone the current reading is for.
    ///
    /// Called by the detail sheet while it is open, and not when the subject
    /// changes: only the sheet draws them, and a hiker looking through six
    /// trails should not cost six geocodes. The sheet asks again whenever
    /// ``placeQuestion`` moves.
    ///
    /// An answer already known is not asked for again, unless its trail's
    /// reading has since been fetched somewhere else (``places``).
    func resolvePlace() async {
        guard let subject = state.subject else { return }
        // *Here* is the reader's own zone, and the sheet has a title for it.
        if case .me = subject { return }
        let key = subject.key
        guard knownPlace(for: subject) == nil else { return }
        let source = readingSource(of: subject)
        guard var place = await lookUpPlace(of: source) else { return }
        // A searched place is looked up for its zone alone, and keeps the name
        // the hiker searched for.
        if case .place = subject {
            place.cityName = nil
        }
        places[key] = (source, place)
        places.touch(key, keepingInFront: nil, limit: WeatherRequestState.trackedSubjectLimit)
    }

    /// The geocode that is out, and the subject of the reading it is about.
    /// ``placeQuestion`` moves when the first reading lands, often for the
    /// very spot being asked about, so a second lookup of it joins this one
    /// rather than cancel it and spend another request.
    @ObservationIgnored private var placeLookup: PlaceLookup?

    private typealias PlaceLookup = (source: WeatherSubject, answer: Task<WeatherPlaceDescription?, Never>)

    /// What the geocoder says about where `source` was fetched.
    ///
    /// The geocode has a task of its own, because the sheet's `.task(id:)`
    /// cancels the lookup it restarts: a geocode cancelled with it would
    /// answer nothing to the lookup that joined it.
    private func lookUpPlace(of source: WeatherSubject) async -> WeatherPlaceDescription? {
        guard let placeNames else { return nil }
        if let placeLookup, placeLookup.source == source {
            return await placeLookup.answer.value
        }
        let answer = Task { await placeNames.place(at: source.coordinate) }
        placeLookup = (source, answer)
        let place = await answer.value
        if placeLookup?.answer == answer {
            placeLookup = nil
        }
        return place
    }

    /// Puts the stored reading on the badge, once, after the first frame.
    ///
    /// Not in ``focus(on:willRequest:)``, which waits for a subject, and so
    /// for a location fix: the badge would be missing for just the seconds
    /// this is here to fill.
    ///
    /// The cache is filled whatever the badge shows, but the badge is taken
    /// only while it is idle, so that an old reading never covers one a launch
    /// has already focused.
    func restoreLastReading() {
        guard !hasRestored else { return }
        hasRestored = true
        guard let stored = store?.load() else { return }
        // A reading that came before the restore is the newer one, and keeps
        // its place.
        let restored = cache[stored.subject.key] ?? stored
        remember(restored.snapshot, for: restored.subject)
        guard state == .idle else { return }
        publish(.reading(restored.snapshot, subject: restored.subject))
    }

    /// Points the badge at `subject`, before anything is fetched for it.
    ///
    /// `willRequest` is whether a forecast is on its way, by the poll's own
    /// decision: it is what tells a spinner from an unavailable badge.
    func focus(on subject: WeatherSubject?, willRequest: Bool) {
        guard let subject else {
            publish(.idle)
            return
        }
        if let cached = cache[subject.key] {
            remember(cached.snapshot, for: cached.subject)
            publish(.reading(cached.snapshot, subject: subject))
        } else if willRequest {
            publish(.loading(subject))
        } else {
            publish(.unavailable(subject))
        }
    }

    /// The light for the walk on `hikeID`, from the newest cached reading that
    /// is about it (``WeatherSubject/isAbout(walkOn:at:)``).
    ///
    /// Asked of the cache and not of the badge, which follows browsing while
    /// the walk goes on. Newest by capture and not by use, since a trail
    /// opened a moment ago can still hold yesterday's reading.
    ///
    /// The light is that of the day in progress at `now`: the day an old
    /// reading was taken on has a dusk that has passed, of which ``DuskWatch``
    /// says nothing. A reading with no day left is passed over, so that it
    /// cannot hide an older one that has some.
    func daylight(
        forWalkOn hikeID: UUID,
        at coordinate: CLLocationCoordinate2D?,
        asOf now: Date
    ) -> WeatherDaylight? {
        cache.values
            .filter { $0.subject.isAbout(walkOn: hikeID, at: coordinate) }
            .sorted { $0.snapshot.capturedAt > $1.snapshot.capturedAt }
            .lazy
            .compactMap { WeatherDaySummary.upcoming(in: $0.snapshot.days, asOf: now).first?.daylight }
            .first
    }

    /// Asks for `subject`'s weather and returns whether it came, which the
    /// poll counts toward the subject's backoff. A failure keeps the reading
    /// already held.
    ///
    /// A cancelled attempt changes nothing, even if its request succeeds: the
    /// poll that replaced this one may have moved the badge. The task is
    /// asked, not the error, because a cancelled request can still answer.
    ///
    /// An answer about a subject that is no longer in front goes in the cache
    /// and nowhere else, behind the one in front, so that late answers cannot
    /// push that one out.
    ///
    /// - Parameter inFront: what the hiker is looking at, read as the answer
    ///   lands. Not the badge's subject, which follows a moment later.
    func update(
        for subject: WeatherSubject,
        inFront: @autoclosure () -> WeatherSubject?
    ) async -> Bool {
        do {
            let snapshot = try await readings.reading(at: subject.coordinate)
            try Task.checkCancellation()
            let inFrontKey = inFront()?.key
            remember(snapshot, for: subject, keeping: inFrontKey)
            guard inFrontKey == subject.key else { return true }
            publish(.reading(snapshot, subject: subject))
            store?.save(snapshot: snapshot, subject: subject)
            return true
        } catch {
            guard !Task.isCancelled else { return false }
            // A missing entitlement, a rate limit and no signal all look the
            // same on the badge. Only this log tells them apart.
            Self.logger.error(
                """
                Weather update failed for \(subject.key, privacy: .private): \
                \(error.localizedDescription, privacy: .public)
                """
            )
            guard inFront()?.key == subject.key else { return false }
            if let cached = cache[subject.key] {
                publish(.reading(cached.snapshot, subject: subject))
            } else {
                publish(.unavailable(subject))
            }
            return false
        }
    }

    /// Interrupts the hiker for a severe alert in the reading on the badge, if
    /// that reading is fresh and about where they are
    /// (``WeatherAlertSession``).
    ///
    /// Asked on every pass of the poll and not from ``update(for:inFront:)``:
    /// starting a walk on the trail already showing fetches nothing, and can
    /// still make its storm the hiker's.
    ///
    /// `session` and `now` are autoclosures because both are read again after
    /// the permission prompt, which can stay up for minutes.
    func announceStandingAlerts(
        during session: @autoclosure () -> WeatherAlertSession,
        asOf now: @autoclosure () -> Date = .now
    ) async {
        guard let (snapshot, subject) = standingReading(during: session(), asOf: now()) else { return }
        await announceAlerts(in: snapshot, for: subject) {
            self.standingReading(during: session(), asOf: now())
        }
    }

    /// The reading on the badge, if its alerts may interrupt the hiker now. A
    /// stale one may not: its warning can have lapsed, and a fetch follows.
    private func standingReading(
        during session: WeatherAlertSession,
        asOf now: Date
    ) -> (WeatherSnapshot, WeatherSubject)? {
        guard case let .reading(snapshot, subject) = state,
              session.covers(subject),
              !snapshot.isStale(asOf: now) else { return nil }
        return (snapshot, subject)
    }

    /// Posts the worst alert over `subject` that has not been said. One
    /// banner, because a second of the same kind replaces the first.
    ///
    /// The permission prompt can stay up for minutes. So nothing is marked as
    /// said before it, and `standing` is read again after it: the walk can
    /// have ended, or the reading been replaced.
    ///
    /// The mark comes before the post, because two attempts can overlap when a
    /// poll is replaced. If the banner is refused, only this pass's marks are
    /// taken back: the same alert may have been said again since.
    private func announceAlerts(
        in snapshot: WeatherSnapshot,
        for subject: WeatherSubject,
        standing: () -> (WeatherSnapshot, WeatherSubject)?
    ) async {
        guard let notifier else { return }
        guard !touchAlertWatch(for: subject).unannounced(in: snapshot.alerts).isEmpty else { return }
        // Asked only with something to say, because the first ask prompts.
        guard await notifier.authorize(),
              !Task.isCancelled,
              let (reading, place) = standing() else { return }
        let pass = UUID()
        var watch = touchAlertWatch(for: place)
        let worthSaying = watch.observed(reading.alerts, by: pass)
        alertWatches[place.key] = watch
        guard let worst = worthSaying.first else { return }
        let shown = await notifier.post(
            MovementReminderWording.severeWeather(
                worst,
                placeName: knownPlace(for: place)?.place.cityName ?? place.placeName ?? ""
            )
        )
        if !shown {
            alertWatches[place.key]?.retract(markedBy: pass)
        }
    }

    /// `subject`'s alert watch, made the most recently used on every pass: the
    /// walked trail's is the last one that should be forgotten.
    private func touchAlertWatch(for subject: WeatherSubject) -> WeatherAlertWatch {
        let watch = alertWatches[subject.key] ?? WeatherAlertWatch()
        alertWatches[subject.key] = watch
        alertWatches.touch(subject.key, keepingInFront: nil, limit: WeatherRequestState.trackedSubjectLimit)
        return watch
    }

    /// Moves the badge, and tells the widget what the badge now says. The only
    /// writer of ``state``.
    ///
    /// Chained rather than fired, because the badge moves in bursts and each
    /// publish reads and then writes one App Group file. Run in any order,
    /// they could leave the widget with the older reading.
    private func publish(_ newState: WeatherBadgeState) {
        guard state != newState else { return }
        state = newState
        guard newState.publishesToWidget else { return }
        let reading = newState.sharedReading
        widgetPublishes.append { [widgetPublisher] in
            await widgetPublisher.publish(reading)
        }
    }

    /// Waits for everything queued for the widget so far, for a suite to
    /// assert on without sleeping.
    func settleWidgetPublishing() async {
        await widgetPublishes.settle()
    }

    /// Caches `snapshot` as the most recently used reading, or the one just
    /// behind `inFrontKey` when that is another subject's.
    private func remember(
        _ snapshot: WeatherSnapshot,
        for subject: WeatherSubject,
        keeping inFrontKey: String? = nil
    ) {
        cache[subject.key] = StoredWeatherReading(snapshot: snapshot, subject: subject)
        cache.touch(
            subject.key,
            keepingInFront: inFrontKey,
            limit: WeatherRequestState.trackedSubjectLimit
        )
    }

    /// Publishes a fixed reading instead of asking WeatherKit, for a
    /// `--ui-test-weather` launch alone.
    #if DEBUG
    func applyUITestSnapshot(
        _ snapshot: WeatherSnapshot = .uiTestFixture,
        subject: WeatherSubject = .uiTestFixtureSubject
    ) {
        remember(snapshot, for: subject)
        publish(.reading(snapshot, subject: subject))
    }
    #endif
}

#if DEBUG
extension WeatherSnapshot {
    /// The reading `--ui-test-weather` publishes. Computed, because a stored
    /// one would grow stale in a long simulator session and dim the badge.
    static var uiTestFixture: Self {
        Self(
            symbolName: "cloud.sun.fill",
            temperature: Measurement(value: 12, unit: UnitTemperature.celsius),
            conditionDescription: "Partly Cloudy",
            capturedAt: .now,
            conditions: .preview,
            hourly: WeatherHourSummary.previewStrip,
            days: WeatherDaySummary.previewWeek,
            alerts: .clear
        )
    }
}

extension WeatherDaylight {
    /// The first day's light in the week `--ui-test-weather` publishes.
    /// Relative to the launch, so that a run in the evening still has light
    /// left.
    static var uiTestFixture: Self {
        let now = Date.now
        return Self(
            sunrise: now.addingTimeInterval(-Preview.sunriseSecondsAgo),
            sunset: now.addingTimeInterval(Preview.sunsetSecondsAhead),
            civilDusk: now.addingTimeInterval(Preview.civilDuskSecondsAhead)
        )
    }

    private enum Preview {
        static let sunriseSecondsAgo: TimeInterval = 9 * 3600
        static let sunsetSecondsAhead: TimeInterval = 90 * 60
        /// Far enough from sunset that a row wired to the wrong one shows.
        static let civilDuskSecondsAhead: TimeInterval = 120 * 60
    }
}

extension WeatherSubject {
    private static let uiTestFixtureLatitude = 47.4979
    private static let uiTestFixtureLongitude = 19.0402

    /// `me`, so that no assertion has to know a place name.
    static let uiTestFixtureSubject = Self.me(
        CLLocationCoordinate2D(
            latitude: uiTestFixtureLatitude,
            longitude: uiTestFixtureLongitude
        )
    )
}
#endif
