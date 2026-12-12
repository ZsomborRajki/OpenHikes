//
//  WeatherManager.swift
//  OpenHikes
//
//  Fetches current conditions for a ``WeatherSubject`` via WeatherKit, and
//  holds what the badge draws.
//
//  Two things here are deliberate and were not true before.
//
//  The published value is a *state*, not an optional snapshot. It used to be
//  `WeatherSnapshot?`, set only on success, which made every way of having no
//  forecast look identical from the outside — and identical, on screen, to a
//  launch that had simply not asked yet. A missing WeatherKit entitlement, a
//  token fetch that failed, a rate limit and a hiker out of signal all
//  produced one log line and a badge that was never drawn at all, which is
//  indistinguishable from a feature that does not exist. ``WeatherBadgeState``
//  makes the difference visible: once there is a subject there is a badge,
//  spinning, reading, or plainly unavailable.
//
//  And readings are cached per subject. A hiker who looks at a trail, then
//  searches a city, then goes back to the trail should see the trail's
//  forecast again immediately rather than watch it be fetched twice — and
//  ``WeatherRequestState`` is already deciding that the second fetch is
//  unnecessary, so without a cache here the two would disagree and the badge
//  would sit empty on a subject the poll considered fresh.
//

import CoreLocation
import Foundation
import Observation
import OpenHikesData
import OrderedCollections
import os
import WeatherKit

/// What the badge over the map actually draws: a symbol, a temperature and a
/// sentence.
///
/// A value type rather than WeatherKit's `CurrentWeather` for two reasons.
/// `CurrentWeather` has no public initializer, so nothing — a preview, a test,
/// a UI automation launch — could ever stand one up, which left the badge the
/// only piece of the interface reachable solely by a live network call against
/// an entitlement. And the badge reads three fields out of a type with
/// dozens, so the narrower value says what it depends on.
nonisolated struct WeatherSnapshot: Equatable, Sendable {
    let symbolName: String
    let temperature: Measurement<UnitTemperature>
    let conditionDescription: String
    /// When the reading itself was produced — not when this app asked for it.
    ///
    /// ``WeatherManager/update(for:inFront:)`` deliberately keeps the last
    /// successful reading when WeatherKit is unavailable, which is right (a
    /// temperature from twenty minutes ago beats an empty badge) and was
    /// previously indistinguishable from a current one, because nothing
    /// recorded how old it was. This is what ``isStale(asOf:policy:)``
    /// answers from.
    ///
    /// Taken from WeatherKit's own `metadata.date` rather than from `Date.now`
    /// at the call site: WeatherKit serves cached payloads, so a response that
    /// arrives instantly is not necessarily a reading taken just now, and
    /// stamping the arrival would reset the age of data that never changed.
    let capturedAt: Date
    /// Everything else the same response carried. See ``WeatherConditions``
    /// for why it is one value rather than nine properties here.
    ///
    /// Not optional. A reading either came out of a `CurrentWeather` — which
    /// carries every one of these — or was restored from the one stored blob,
    /// and a blob written before these fields existed simply fails to decode
    /// and is re-fetched within seconds of launch. That is the reset policy
    /// rather than an oversight: see ``WeatherReadingStore``.
    let conditions: WeatherConditions
    /// The next few hours, from the same response — see
    /// ``WeatherHourSummary``.
    ///
    /// Empty rather than optional, and defaulted, because empty is a thing
    /// that genuinely happens: a reading restored from a blob written before
    /// this field existed, and a provider that answered `.current` but had no
    /// hourly data for the point. Both mean the same thing to the sheet, which
    /// is to draw no strip. Unlike ``conditions``, an absent strip does not
    /// make the reading wrong, so it does not fail the decode.
    let hourly: [WeatherHourSummary]
    /// The week ahead, from the same response — see ``WeatherDaySummary``.
    ///
    /// **Empty rather than optional, which is ``hourly``'s treatment and
    /// deliberately not ``daylight``'s.** The worry that argues for an
    /// optional is real: `.daily` was in the request before anything read more
    /// than its first day, so a blob written by one of those builds carries no
    /// week, and that is not the same fact as a provider with no daily
    /// forecast for the point. It is answered by the reset policy rather than
    /// by a third state — the stored field is non-optional, so such a blob
    /// fails to decode once and is replaced seconds after launch rather than
    /// being read as an answer about the weather. See ``WeatherReadingStore``,
    /// whose header calls that the whole cost of adding a field.
    ///
    /// An optional would buy nothing here anyway. ``daylight`` is optional
    /// because *absent* and *present with no sunset* are different things a
    /// reader can see; `nil` and `[]` are not, because the only code that
    /// reads this asks one question of it, which is whether there are rows to
    /// draw.
    let days: [WeatherDaySummary]
    /// The day's light and its temperature range — see ``WeatherDaylight``.
    ///
    /// The day the reading was taken on. The walk's dusk is read from it, and
    /// a reading from another day has a dusk that has passed. The sheet's
    /// *Daylight* card draws the day in progress instead, from ``days`` —
    /// see ``WeatherToday``.
    ///
    /// **Optional, where ``conditions`` is not and ``hourly`` is empty-but-
    /// present.** The three are deliberately different and the difference is
    /// the reset policy. A blob written before `conditions` existed *should*
    /// fail to decode and be refetched, because a reading without them is
    /// wrong. An empty strip is a real answer. And an absent daylight is a
    /// real answer twice over: a provider with no daily data for the point,
    /// and a reading restored from a build that did not ask for `.daily` — so
    /// this one is `nil`-able rather than decode-failing, and an old blob
    /// keeps working until the next fetch fills it in.
    let daylight: WeatherDaylight?
    /// What `.alerts` said about this place — see ``WeatherAlerts``.
    ///
    /// Optional for the reason ``daylight`` is, plus one that is specific to
    /// it and sharper: the type's own ``WeatherAlerts/unavailable`` already
    /// means *nobody is watching here*, and a blob written by a build that
    /// never asked for `.alerts` must not decode as that. "This build did not
    /// ask" and "this region has no alerting partner" are different facts and
    /// only one of them is about the weather, so the absent case is the
    /// optional's `nil` and `unavailable` is kept for the answer WeatherKit
    /// actually gave.
    let alerts: WeatherAlerts?

    init(
        symbolName: String,
        temperature: Measurement<UnitTemperature>,
        conditionDescription: String,
        capturedAt: Date,
        conditions: WeatherConditions,
        hourly: [WeatherHourSummary] = [],
        days: [WeatherDaySummary] = [],
        daylight: WeatherDaylight? = nil,
        alerts: WeatherAlerts? = nil
    ) {
        self.symbolName = symbolName
        self.temperature = temperature
        self.conditionDescription = conditionDescription
        self.capturedAt = capturedAt
        self.conditions = conditions
        self.hourly = hourly
        self.days = days
        self.daylight = daylight
        self.alerts = alerts
    }

    init(
        _ weather: CurrentWeather,
        hourly: [WeatherHourSummary] = [],
        days: [WeatherDaySummary] = [],
        daylight: WeatherDaylight? = nil,
        alerts: WeatherAlerts? = nil
    ) {
        self.init(
            symbolName: weather.symbolName,
            temperature: weather.temperature,
            conditionDescription: weather.condition.description,
            capturedAt: weather.metadata.date,
            conditions: WeatherConditions(weather),
            hourly: hourly,
            days: days,
            daylight: daylight,
            alerts: alerts
        )
    }
}

extension WeatherHourSummary {
    /// The one place WeatherKit's hourly shape is read.
    ///
    /// `nonisolated` for the reason ``WeatherConditions``' own mapping is: the
    /// caller is a nonisolated initializer on a value that has to be able to
    /// cross actors.
    ///
    /// Trimmed to ``WeatherHourlyPolicy/horizon`` here rather than at the
    /// screen, because everything downstream of this stores what it is given:
    /// `.hourly` answers with days of data and all of it would otherwise be
    /// written to `UserDefaults` on every successful fetch.
    ///
    /// **The hour in progress is kept, and the hours already gone are not**
    /// — ``WeatherHourSummary/upcoming(in:asOf:)`` is the rule, and the sheet
    /// applies it a second time on the way to the screen, as it does the
    /// days'. Mapped before it is trimmed for the reason the days' mapping
    /// gives: one spelling of the rule, not two. Anchored to the reading's
    /// own timestamp rather than to `Date.now` for the reason
    /// ``WeatherSnapshot/capturedAt`` gives: a cached payload is not
    /// necessarily a reading taken now.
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
    /// The one place WeatherKit's daily shape is read as a forecast.
    ///
    /// The other reader of `.daily` is ``WeatherDaylight``, which takes one
    /// day's sun out of the same ten. They are deliberately separate: that one
    /// answers *when does the light go on the day the reading was taken*, for
    /// the walk's dusk, and this one answers *which day should I walk*, which
    /// is a fact about the week. Each day keeps its own sun as well, for the
    /// sheet's *Daylight* card, which draws the day in progress when the
    /// sheet opens rather than the day the reading was taken on — see
    /// ``WeatherToday``.
    ///
    /// `nonisolated` for the reason ``WeatherHourSummary``'s own mapping is:
    /// the caller is a nonisolated initializer on a value that has to cross
    /// actors.
    ///
    /// **Trimmed to ``WeatherDailyPolicy/horizon`` here rather than at the
    /// screen**, because everything downstream stores what it is given, and
    /// `.daily` answers with ten days that would otherwise be written to
    /// `UserDefaults` on every successful fetch.
    ///
    /// **The day in progress is kept, and the days already gone are not** —
    /// ``WeatherDaySummary/upcoming(in:asOf:calendar:)`` is the rule, and the
    /// sheet applies it a second time on the way to the screen because
    /// nothing here expires: what this trims is the response, and a reading
    /// is drawn for as long as no later one replaces it.
    ///
    /// Anchored to `start`, the reading's own timestamp, rather than to
    /// `Date.now`, for the reason ``WeatherSnapshot/capturedAt`` gives:
    /// WeatherKit serves cached payloads, and a response that arrives at
    /// 00:05 may be a reading taken yesterday.
    ///
    /// Mapped before it is trimmed rather than after, which costs three
    /// values nobody draws and buys the one predicate: the *same* rule has to
    /// hold here and at the sheet, and two spellings of it would agree until
    /// somebody changed one.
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
    /// The one place WeatherKit's own shape is read.
    ///
    /// `nonisolated` because the caller is: `SWIFT_DEFAULT_ACTOR_ISOLATION` is
    /// `MainActor` here, so an extension written without it is main-actor
    /// isolated and unreachable from ``WeatherSnapshot``'s own nonisolated
    /// initializer — which is the whole point of that type being a value that
    /// can cross actors.
    ///
    /// Here rather than beside the type for the reason ``WeatherSnapshot``
    /// gives: these values exist so that a preview, a suite or a UI automation
    /// launch can build a reading without the framework, and an import in that
    /// file would take the whole point away.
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
            // Converted through the dimension rather than read off `.value`,
            // which would be trusting the provider to have handed over the
            // unit its documentation names. A depth per hour expressed as a
            // speed is a millionth of a kilometre per hour, so this is exact
            // whatever unit the measurement arrives in.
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
    /// WeatherKit's bands, one for one.
    ///
    /// Spelled out rather than bridged through a raw value, so the two
    /// spellings are matched here on purpose rather than by whatever
    /// `init(rawValue:)` happened to find.
    ///
    /// A band this build has never heard of reads as ``extreme``, which is the
    /// conservative direction for a sun-exposure reading: the failure of
    /// over-reporting is a hiker who puts a hat on, and the failure of
    /// under-reporting is the other one.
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

/// Everything the badge can be, once there is something to be about.
///
/// ``idle`` is the only state that draws nothing, and it means exactly one
/// thing: nobody has focused a subject yet. Every other state puts a badge on
/// screen, which is the point — see this file's header.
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

    /// What the badge draws.
    ///
    /// Assigned only by ``publish(_:)``, which is what keeps the widget's
    /// temperature on whatever this is showing. Six places move the badge and
    /// a seventh will be added one day; routing them through one call is the
    /// difference between that being free and it being a corner of the home
    /// screen that quietly stops agreeing with the app.
    private(set) var state: WeatherBadgeState = .idle

    /// The reading currently on screen, if there is one.
    ///
    /// Kept as a name of its own because the detail sheet asks this question
    /// and only this question — it has no use for the subject or for why there
    /// is nothing.
    var current: WeatherSnapshot? { state.snapshot }

    /// Readings and their original subjects by ``WeatherSubject/key``, least-
    /// to most-recently used. A moving focus must not move the cached
    /// forecast's source: the walk's daylight check measures against it.
    ///
    /// Uses the same limit and focus recency as ``WeatherRequestState``, so
    /// revisiting a fresh subject keeps both its reading and request history.
    @ObservationIgnored private var cache: OrderedDictionary<String, StoredWeatherReading> = [:]

    /// Where a reading comes from — see ``WeatherReadingFetching``.
    @ObservationIgnored private let readings: any WeatherReadingFetching
    /// The transport a severe-weather banner goes out through, or `nil` for a
    /// launch that must not post one — which is every test launch, exactly as
    /// ``OpenHikesModel/makeMovementReminderController(defaults:)`` decides
    /// for the movement reminders.
    @ObservationIgnored private let notifier: (any MovementReminderNotifying)?
    /// One watch per subject, bounded the same way ``cache`` is and for the
    /// same reason. See ``announceAlerts(in:for:standing:)`` for why it is per
    /// subject rather than one for the app.
    @ObservationIgnored private var alertWatches: OrderedDictionary<String, WeatherAlertWatch> = [:]
    @ObservationIgnored private let store: WeatherReadingStore?
    /// Where the badge's reading reaches the home screen widget. A suite hands
    /// this a counter, for the reason ``TrailWidgetReload`` takes one.
    @ObservationIgnored private let widgetPublisher: WeatherWidgetPublisher
    /// The tail of the publish chain — see ``publish(_:)``. Never cancelled:
    /// a publish that has started is a file the widget is about to read, and
    /// abandoning it half-written is the one outcome worse than a late one.
    @ObservationIgnored private var pendingWidgetPublish: Task<Void, Never>?
    /// `nil` for a launch that must not reach the network — see
    /// ``WeatherPlaceNaming``. The sheet is then headed exactly as it was
    /// before that file existed.
    @ObservationIgnored private let placeNames: (any WeatherPlaceNaming)?

    /// The city and zone a subject's forecast turned out to be for, keyed by
    /// ``WeatherSubject/key``, each with the subject of the reading it was
    /// asked about.
    ///
    /// The same key and the same limit as ``cache``, so a hiker going back to
    /// a trail gets its title back for free alongside its reading. A city is a
    /// property of the place rather than of the weather, so unlike a snapshot
    /// it never goes stale: nothing here expires.
    ///
    /// **But a trail's key outlives its place.** Its coordinate follows the
    /// hiker once they are out on it — see ``WeatherFocus/hikerMoved(to:)`` —
    /// and the forecast fetched there can be for another town, with days that
    /// begin at another zone's midnight across a border. So an answer stands
    /// only while the reading on the badge is the one it was asked about —
    /// see ``readingSource(of:)``.
    @ObservationIgnored private var places: OrderedDictionary<String, KnownPlace> = [:]

    /// What the geocoder said, and the subject of the reading it was asked
    /// about.
    private typealias KnownPlace = (source: WeatherSubject, place: WeatherPlaceDescription)

    /// What the detail sheet heads itself with and names its days and clock times in, and
    /// which reading it belongs to.
    ///
    /// Observed, because the title is drawn before the geocode lands and has
    /// to be redrawn when it does. Carries the reading's subject rather than
    /// only the name so that an answer arriving after the hiker has moved on
    /// is discarded by ``cityName`` rather than published over a different
    /// trail — the same rule ``CommunityBrowser``'s `areaName` follows, and
    /// for the same reason.
    private var resolvedPlace: KnownPlace?

    /// What to call the place the current reading is for, or `nil` to fall
    /// back to whatever the subject calls itself.
    ///
    /// Computed against the live reading, so it answers `nil` the instant the
    /// badge moves on, or its trail's reading is replaced by one fetched
    /// somewhere else, rather than leaving a stale city over it.
    var cityName: String? {
        currentPlace?.cityName
    }

    /// The zone the current reading's clock times and forecast days belong to, or `nil`
    /// when it is the reader's own or nobody has said — see
    /// ``WeatherPlaceNaming``.
    var forecastTimeZone: TimeZone? {
        currentPlace?.timeZone
    }

    private var currentPlace: WeatherPlaceDescription? {
        guard let resolvedPlace, let subject = state.subject,
              resolvedPlace.source == readingSource(of: subject) else { return nil }
        return resolvedPlace.place
    }

    /// What ``resolvePlace()`` would be asked about now, for the detail sheet
    /// to key its lookup on — see ``WeatherPlaceQuestion``. `nil` where there
    /// is nothing to ask: no subject, or the hiker's own.
    ///
    /// The reading's source from ``cache``, and never ``readingSource(of:)``'s
    /// fallback to the badge's subject, whose trail follows the hiker before
    /// a reading does: keyed on that, every step before the first reading
    /// lands would be a geocode.
    var placeQuestion: WeatherPlaceQuestion? {
        guard let subject = state.subject else { return nil }
        if case .me = subject { return nil }
        return WeatherPlaceQuestion(subjectKey: subject.key, readingSource: cache[subject.key]?.subject)
    }

    /// The subject `subject`'s reading was requested for — ``cache``'s rather
    /// than the badge's — which is where that reading's days begin at
    /// midnight.
    ///
    /// The two differ while the focus follows the hiker: the badge moves at
    /// once and its reading only when the next fetch lands, which is why
    /// ``cache`` keeps a subject of its own. `subject` itself before there is
    /// a reading, when a title is all the sheet has to draw.
    private func readingSource(of subject: WeatherSubject) -> WeatherSubject {
        cache[subject.key]?.subject ?? subject
    }

    /// What the geocoder said about where `subject`'s reading is from, if it
    /// has been asked since that reading was fetched there.
    private func knownPlace(for subject: WeatherSubject) -> KnownPlace? {
        guard let known = places[subject.key], known.source == readingSource(of: subject) else { return nil }
        return known
    }

    /// Whether ``restoreLastReading()`` has already run.
    ///
    /// The restore is eager and happens exactly once. Guarding on `state`
    /// alone would not be enough: a launch whose first focus lands before the
    /// restore leaves the badge non-idle, and without this flag the restore
    /// would still be sitting there waiting to fire on the next call.
    @ObservationIgnored private var hasRestored = false

    /// Builds the manager. **Reads nothing**, which is the point.
    ///
    /// This runs during app composition, before the first frame, and the
    /// restore it used to do here cost 18-27 ms of the main thread — a decode
    /// for a badge that has nothing to draw against until a location fix
    /// arrives. See ``restoreLastReading()`` for where it went and why the
    /// time is *relocated* rather than saved.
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

    /// Looks up the city the current subject's forecast is for, and its time
    /// zone, if it is the kind of subject that borrows them.
    ///
    /// **Called by the detail sheet while it is open, not when the subject
    /// changes.** Only the sheet draws the name, and a hiker who selects six
    /// trails looking for the right one should not spend six geocodes on
    /// titles nobody asked to see — the same bargain
    /// ``CommunityNearbyScope/publishedOnly`` strikes for Overpass. The sheet
    /// calls this as it opens, and again whenever ``placeQuestion`` moves
    /// under it — see ``WeatherPlaceQuestion``.
    ///
    /// Idempotent and cheap on the second call: a cached city is published
    /// without a round trip, so reopening the sheet costs nothing, and a call
    /// made while the same place is being asked about waits for that answer
    /// (``placeLookup``). The exception is a trail whose reading has since
    /// been fetched somewhere else, because its focus follows the hiker — see
    /// ``places``. That one is asked about again, as its reading lands under
    /// an open sheet, which draws the hike's name and the reader's zone until
    /// the answer does: for a trail that follows the hiker, the zone they are
    /// standing in.
    func resolvePlace() async {
        guard let subject = state.subject else { return }
        // ``WeatherSubject/me`` is *here*, which the sheet says by saying
        // "Weather", and whose days begin at the reader's own midnight.
        if case .me = subject { return }
        let key = subject.key
        if let known = knownPlace(for: subject) {
            resolvedPlace = known
            return
        }
        // Where the reading was fetched rather than where the badge is: the
        // days on the sheet begin at midnight there.
        let source = readingSource(of: subject)
        guard var place = await lookUpPlace(of: source) else { return }
        // A searched place keeps its zone and nothing else. It is already a
        // place the hiker named by searching for it, and replacing what they
        // typed with its administrative parent would be answering a question
        // nobody asked.
        if case .place = subject {
            place.cityName = nil
        }
        places[key] = (source, place)
        places.touch(key, keepingInFront: nil, limit: WeatherRequestState.trackedSubjectLimit)
        resolvedPlace = (source, place)
    }

    /// The geocode out now, and the subject of the reading it is about.
    ///
    /// The sheet's lookup restarts whenever ``placeQuestion`` moves, and it
    /// moves when the first reading lands, often for the very spot the sheet
    /// opened on and is still asking about: the title is asked of the trail
    /// where the badge found it, and the reading is fetched there too. Asking
    /// again would cancel the geocode out and send the same one, a second
    /// round trip against the geocoder's rate limit with the title waiting on
    /// it. So a lookup of the same place joins this one.
    @ObservationIgnored private var placeLookup: PlaceLookup?

    private typealias PlaceLookup = (source: WeatherSubject, answer: Task<WeatherPlaceDescription?, Never>)

    /// What the geocoder says about where `source` was fetched, asked once
    /// however many lookups wait on it — see ``placeLookup``.
    ///
    /// The geocode runs in a task of its own rather than the caller's. The
    /// sheet's `.task(id:)` cancels the lookup it restarts, and a geocode
    /// cancelled with it would answer nothing to the lookup that joined it.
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

    /// Puts the stored reading back on the badge, once, after the first frame.
    ///
    /// The restore itself is not decoration. Without it a cold launch shows
    /// nothing until a fix arrives *and* a network round trip comes back —
    /// half a minute in which the weather feature looks absent. The restored
    /// reading is almost always old enough to be drawn dimmed, which is
    /// exactly what it is: last night's weather, labelled as such by the same
    /// staleness rule a live reading is held to.
    ///
    /// What moved is *when*. It used to run inside `init`, on the composition
    /// path, where it was the only part of launch that was both this app's and
    /// deferrable — opening the SwiftData container is larger and the app
    /// cannot start without it. The payload is one small JSON object out of
    /// `UserDefaults`, so most of that time is first-touch of Foundation's
    /// decoding machinery in the process rather than the bytes: **this pushes
    /// the cost past the first frame rather than deleting it**, which is the
    /// right trade for time-to-first-frame and is not a saving to claim.
    ///
    /// Eager rather than lazy inside ``focus(on:willRequest:)``. Lazy-on-focus
    /// reads tidier and is wrong: `focus` is driven by the poll loop, which
    /// needs a subject, which needs a location fix — so it would reintroduce
    /// the exact gap the restore exists to close.
    ///
    /// The cache is seeded whatever the badge is showing, so a subject the
    /// hiker returns to is answered from the restore rather than fetched
    /// again. The *state* is only taken when nothing has claimed the badge
    /// yet: a launch that has already focused somewhere — or published the
    /// UI-test fixture — must not have last night's reading put over it.
    func restoreLastReading() {
        guard !hasRestored else { return }
        hasRestored = true
        guard let stored = store?.load() else { return }
        // A reading that arrived before the restore keeps its data and
        // source location; the stored one only fills a missing cache entry.
        let restored = cache[stored.subject.key] ?? stored
        remember(restored.snapshot, for: restored.subject)
        guard state == .idle else { return }
        publish(.reading(restored.snapshot, subject: restored.subject))
    }

    /// Points the badge at `subject`, before anything is fetched for it.
    ///
    /// `willRequest` is the poll loop's own decision, passed in rather than
    /// re-derived: it is the difference between a subject whose forecast is on
    /// its way and one the backoff has ruled out, and the badge should not
    /// spin for the second.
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

    /// Today's light for the walk on `hikeID`, from the newest cached reading
    /// that is about it — see ``WeatherSubject/isAbout(walkOn:at:)``.
    ///
    /// Asked of the cache rather than of the badge. The badge follows
    /// browsing and the walk does not, so a hiker who glances at a trail in
    /// another country and pockets the phone leaves the badge there for the
    /// rest of the walk; the walked trail's own reading, still cached, is the
    /// walk's dusk all the same. Each entry is measured against the subject
    /// it was requested for, since a focus that moves reuses the forecast
    /// before a new one arrives. The newest capture wins because the cache is
    /// ordered by use, and a trail last opened yesterday still holds
    /// yesterday's dusk.
    func daylight(forWalkOn hikeID: UUID, at coordinate: CLLocationCoordinate2D?) -> WeatherDaylight? {
        cache.values
            .filter { $0.snapshot.daylight != nil && $0.subject.isAbout(walkOn: hikeID, at: coordinate) }
            .max { $0.snapshot.capturedAt < $1.snapshot.capturedAt }?
            .snapshot.daylight
    }

    /// Fetches current weather for `subject`, keeping the last reading for it
    /// when WeatherKit is temporarily unavailable.
    ///
    /// Returns whether the request succeeded, which is what the poll loop
    /// records against the subject's backoff.
    ///
    /// **A cancelled attempt says nothing, whatever the request came back
    /// with.** The poll belongs to a SwiftUI `.task` and this manager outlives
    /// it, so a request can still answer or throw after its loop has been
    /// cancelled and the one that replaced it has moved the badge. Nothing
    /// of it reaches the badge, the cache, the store or the widget. A spinner
    /// left behind is the next loop's, whose first pass asks again, and the
    /// `false` goes nowhere: the backoff it would count against ends with its
    /// loop.
    ///
    /// Asked of the task rather than of the error, because a cancelled request
    /// may still succeed, and WeatherKit need not fail one with Swift's own
    /// error. That error from a loop still running is an ordinary failure:
    /// the loop is there to back off, and its badge has to stop spinning.
    ///
    /// **An answer about a subject the hiker has left is kept, and not
    /// shown.** The loop asks for a subject without waiting on the answer, so
    /// the hiker can open another trail while the first one's request is
    /// still out, and that trail owns the badge from then on. The reading
    /// goes in the cache, where going back to the first trail finds it, and
    /// nowhere else: not the badge, the store or the widget, which are all
    /// about what the badge shows. A failure leaves the badge as it is. It
    /// goes in behind the subject in front, so that a run of late answers
    /// cannot push that subject's reading out of the cache.
    ///
    /// `inFront` is the hiker's focus, read when the answer lands. Not the
    /// badge's subject: the badge follows the focus only once the loop has
    /// taken the wake, so for a moment after another trail is opened it is
    /// still about the old one, and an answer landing in that moment would
    /// go on the badge, the store and the widget for a trail nobody is
    /// looking at any more.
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
            // WeatherKit's failure modes are the opaque ones — a missing
            // entitlement, a token fetch that failed, a rate limit, an
            // unsupported region — and they are indistinguishable from a
            // hiker simply being out of signal, which is the one the backoff
            // is designed for. The log is still the only place the difference
            // can be read, but the *fact* of it now reaches the screen.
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

    /// Interrupts the hiker for anything severe standing over the reading on
    /// the badge, if that reading is about where they are.
    ///
    /// **Only while a walk or a recording is under way** — see
    /// ``WeatherAlertSession``. Browsing trails moves the badge from one
    /// ridge to the next, and none of those is weather anybody is out in.
    ///
    /// Asked by the poll loop on every pass rather than from
    /// ``update(for:inFront:)``, because the moment an alert becomes the
    /// hiker's is not always a fetch: starting a walk on the trail already
    /// showing changes nothing the poll would request for, and the reading
    /// that came in while they were browsing it is the one with the storm in
    /// it. Repeating the call costs nothing — the watch says each alert once.
    ///
    /// A stale reading is not announced. The restored one at launch is
    /// usually last night's, and a walk adopted on relaunch should hear about
    /// the storm from the fetch that follows, not from a warning that may
    /// already have lapsed.
    ///
    /// **`session` and `now` are read twice: before the permission prompt and
    /// again after it.** Hence the autoclosures. The first prompt waits on the
    /// hiker for as long as they leave it up, and by the time it is answered
    /// the walk may have ended, the badge may have moved or cleared, the alert
    /// may have lapsed, and the poll that asked may have been cancelled. A
    /// session or a clock captured before the prompt cannot say any of that,
    /// so the answer is weighed against what is true when it arrives.
    func announceStandingAlerts(
        during session: @autoclosure () -> WeatherAlertSession,
        asOf now: @autoclosure () -> Date = .now
    ) async {
        guard let (snapshot, subject) = standingReading(during: session(), asOf: now()) else { return }
        await announceAlerts(in: snapshot, for: subject) {
            self.standingReading(during: session(), asOf: now())
        }
    }

    /// The reading on the badge, if its alerts may interrupt the hiker now:
    /// fresh, and about somewhere `session` covers.
    private func standingReading(
        during session: WeatherAlertSession,
        asOf now: Date
    ) -> (WeatherSnapshot, WeatherSubject)? {
        guard case let .reading(snapshot, subject) = state,
              session.covers(subject),
              !snapshot.isStale(asOf: now) else { return nil }
        return (snapshot, subject)
    }

    /// Posts the worst alert not said yet over `subject`.
    ///
    /// Everything about *whether* is in ``WeatherAlertWatch``, which is a
    /// value type with no clock and no framework in it; this is the call that
    /// follows, exactly the split ``MovementReminderController`` keeps with
    /// its notifier.
    ///
    /// **One banner, even when several alerts are new.** The kind's identifier
    /// is its own, so a second post would replace the first rather than stack
    /// under it — and the worst one is what `observed(_:by:)` returns first.
    /// Three warnings over one ridge is a sheet to open, not three banners.
    ///
    /// A watch per subject, because an alert already announced over one ridge
    /// is news again over another: it is a different place being warned about.
    ///
    /// **Said only once it can be.** The watch is asked before permission and
    /// told after it: a refused or failed `authorize()` leaves the alert
    /// unsaid, so the poll after the hiker allows notifications in Settings
    /// still has it to post. And the telling happens after the suspension, in
    /// the same main-actor turn as the decision to post, so two attempts that
    /// overlap while a prompt is up cannot both post: whichever resumes first
    /// marks the alert, and the other finds nothing left to say.
    ///
    /// **And only about what still stands once it can be.** After the prompt,
    /// `standing` re-reads the badge and the session, and what is told and
    /// posted comes from that rather than from `snapshot` and `subject`. A
    /// cancelled attempt, or one whose reading is no longer the hiker's — the
    /// walk ended, the badge moved to a trail being browsed, the reading went
    /// stale — says nothing and spends nothing, so the alert is still there
    /// for the pass that next finds it standing. A reading replaced while the
    /// prompt was up is the one asked about, so a storm that cleared is not
    /// announced from the reading that had it. Outside the UI-test fixture
    /// only the poll loop moves the badge, and the loop that asked is waiting
    /// on this call, so a badge that moved behind the prompt was moved by a
    /// loop started after that one was cancelled.
    ///
    /// **And taken back if the banner never went up.** Permission given is
    /// not a banner shown: the system can still refuse the request. What this
    /// pass marked is unmarked then, so the next poll that finds the warning
    /// standing posts it. The mark still comes before the post, so an attempt
    /// overlapping this one finds nothing to say while the post is out. Only
    /// this pass's marks go, never the alerts by name: while the post was
    /// out, other subjects can have evicted this watch, and a fresh one can
    /// have said the same warning in a banner that went up.
    private func announceAlerts(
        in snapshot: WeatherSnapshot,
        for subject: WeatherSubject,
        standing: () -> (WeatherSnapshot, WeatherSubject)?
    ) async {
        guard let notifier, let alerts = snapshot.alerts else { return }
        guard !touchAlertWatch(for: subject).unannounced(in: alerts).isEmpty else { return }
        // Asked rather than assumed, and asked only when there is something to
        // say: `authorize()` prompts the first time, and a prompt that arrives
        // because a storm warning just came in is a question about something
        // the hiker is in the middle of. One at launch is a question about
        // something that may never happen.
        guard await notifier.authorize(),
              !Task.isCancelled,
              let (reading, place) = standing(),
              let standingAlerts = reading.alerts else { return }
        let pass = UUID()
        var watch = touchAlertWatch(for: place)
        let worthSaying = watch.observed(standingAlerts, by: pass)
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

    /// `subject`'s alert watch, made the most recently used so the bound
    /// evicts some other subject's first.
    ///
    /// Touched on every announcement pass, not only the ones that say
    /// something: a warning standing over the walked trail is asked about on
    /// every poll, and its watch is the last one that should be forgotten.
    private func touchAlertWatch(for subject: WeatherSubject) -> WeatherAlertWatch {
        let watch = alertWatches[subject.key] ?? WeatherAlertWatch()
        alertWatches[subject.key] = watch
        alertWatches.touch(subject.key, keepingInFront: nil, limit: WeatherRequestState.trackedSubjectLimit)
        return watch
    }

    /// Moves the badge, and tells the widget what the badge now says.
    ///
    /// The only writer of ``state``. The widget draws a temperature it cannot
    /// fetch, so every move of the badge that has something new to say is also
    /// a publish — see ``WeatherWidgetPublisher``, which decides on its own
    /// whether the new state is worth a redraw and does both off the main
    /// thread.
    ///
    /// **Chained rather than fired**, for the reason
    /// `HikeLiveActivityController.enqueue(_:)` chains: the badge moves in
    /// bursts — a focus, then the fetch that answers it, sometimes a second
    /// subject on top — and each publish is a read of the App Group file
    /// followed by a write of it. Unstructured tasks racing into that file
    /// would settle in whatever order the global executor happened to run
    /// them, which for the commonest burst means a widget left holding the
    /// *older* reading until the next badge move, up to
    /// ``SharedWeatherReading/maximumAge`` later.
    private func publish(_ newState: WeatherBadgeState) {
        guard state != newState else { return }
        state = newState
        guard newState.publishesToWidget else { return }
        let reading = newState.sharedReading
        let previous = pendingWidgetPublish
        pendingWidgetPublish = Task { [widgetPublisher] in
            await previous?.value
            await widgetPublisher.publish(reading)
        }
    }

    /// Waits for everything queued for the widget so far.
    ///
    /// A test seam, and the reason the suites can assert on a stub without
    /// sleeping: the publish is `async` and deliberately off the main thread,
    /// so "the reading landed" is only answerable by draining. See
    /// `HikeLiveActivityController.settle()`.
    func settleWidgetPublishing() async {
        await pendingWidgetPublish?.value
    }

    /// Caches `snapshot` as the most recently used reading, or the one just
    /// behind `inFrontKey` when that is another subject's, as
    /// ``WeatherRequestState`` orders the same subjects.
    private func remember(
        _ snapshot: WeatherSnapshot,
        for subject: WeatherSubject,
        keeping inFrontKey: String? = nil
    ) {
        // The reading is stored where the subject already sits and the entry
        // is *then* moved to the end of the recency order, by the rule
        // ``WeatherRequestState`` applies to the same subjects
        // (`OrderedDictionary+Recency.swift`).
        cache[subject.key] = StoredWeatherReading(snapshot: snapshot, subject: subject)
        cache.touch(
            subject.key,
            keepingInFront: inFrontKey,
            limit: WeatherRequestState.trackedSubjectLimit
        )
    }

    /// Publishes a fixed reading instead of asking WeatherKit.
    ///
    /// Only reachable from a `--ui-test-weather` launch: the badge is the one
    /// control on the first screen whose presence depends on an entitlement, a
    /// token and a network round trip, so without this it was either absent
    /// from every automated run or a source of flakes in all of them.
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
    /// The reading `--ui-test-weather` publishes.
    ///
    /// Deliberately unmistakable: a temperature no simulator's real location
    /// is likely to report, so a test that finds this value knows the badge is
    /// drawing the fixture rather than something that arrived by accident.
    ///
    /// Computed rather than stored, so every launch gets a reading captured at
    /// that launch. A `static let` is initialized once and would hand a long
    /// simulator session a fixture that ages past the staleness window, which
    /// would dim the badge in a test that never asked about staleness.
    static var uiTestFixture: Self {
        Self(
            symbolName: "cloud.sun.fill",
            temperature: Measurement(value: 12, unit: UnitTemperature.celsius),
            conditionDescription: "Partly Cloudy",
            capturedAt: .now,
            conditions: .preview,
            hourly: WeatherHourSummary.previewStrip,
            days: WeatherDaySummary.previewWeek,
            daylight: .uiTestFixture
        )
    }
}

extension WeatherDaylight {
    /// The daylight `--ui-test-weather` publishes.
    ///
    /// Relative to the launch rather than at fixed clock times, for the reason
    /// ``WeatherSnapshot/uiTestFixture`` is computed: a run at nine in the
    /// evening would otherwise find a dusk that had already passed and no
    /// *Light remaining* row to assert on. Two hours of light left is enough
    /// to be unambiguous in either direction.
    static var uiTestFixture: Self {
        let now = Date.now
        return Self(
            sunrise: now.addingTimeInterval(-Preview.sunriseSecondsAgo),
            sunset: now.addingTimeInterval(Preview.sunsetSecondsAhead),
            civilDusk: now.addingTimeInterval(Preview.civilDuskSecondsAhead),
            highTemperature: Measurement(
                value: Preview.highCelsius,
                unit: UnitTemperature.celsius
            ),
            lowTemperature: Measurement(
                value: Preview.lowCelsius,
                unit: UnitTemperature.celsius
            )
        )
    }

    /// Named so the linter can tell a reading from an arithmetic constant, the
    /// way ``WeatherConditions``' own preview values are.
    private enum Preview {
        /// Nine hours ago, so the fixture reads as an afternoon.
        static let sunriseSecondsAgo: TimeInterval = 9 * 3600
        static let sunsetSecondsAhead: TimeInterval = 90 * 60
        /// Half an hour after sunset, which is about what civil dusk is at
        /// temperate latitudes — and far enough from it that a row wired to
        /// the wrong one shows.
        static let civilDuskSecondsAhead: TimeInterval = 120 * 60
        static let highCelsius: Double = 16
        static let lowCelsius: Double = 4
    }
}

extension WeatherSubject {
    private static let uiTestFixtureLatitude = 47.4979
    private static let uiTestFixtureLongitude = 19.0402

    /// The subject `--ui-test-weather` publishes against. `me`, so the badge
    /// draws its "here" form and no assertion has to know a place name.
    static let uiTestFixtureSubject = Self.me(
        CLLocationCoordinate2D(
            latitude: uiTestFixtureLatitude,
            longitude: uiTestFixtureLongitude
        )
    )
}
#endif
