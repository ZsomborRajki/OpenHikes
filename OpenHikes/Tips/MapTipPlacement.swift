//
//  MapTipPlacement.swift
//  OpenHikes
//
//  Where on the map the main screen's tip belongs at this moment, if anywhere.
//  Decided from what the map can see rather than from TipKit, so a suite can
//  ask every case without a tip store. The card itself is
//  `MapTipCards.swift`'s.
//

nonisolated enum MapTipPlacement: Equatable {
    /// Above the pill on the map's leading edge, for *Record a Hike* or *Make
    /// a Trail*, and carrying which, so that a change from one to the other is
    /// a change.
    case abovePill(tipID: String)
    /// Under the *Community* tab's *Search this area* pill.
    case underAreaSearch

    /// - Parameters:
    ///   - tipID: The main group's due tip, or `nil` when none is.
    ///   - creationTipsAreWanted: See ``CreationTipsAudience/wantsTips``.
    ///   - pillIsOffered: Whether the leading pill is on the map, which it is
    ///     only while nothing is pushed.
    ///   - areaSearchIsIdle: Whether *Search this area* is on the map and not
    ///     in the middle of a search.
    init?(tipID: String?, creationTipsAreWanted: Bool, pillIsOffered: Bool, areaSearchIsIdle: Bool) {
        switch tipID {
        case let id? where id == RecordHikeTip.tipID || id == MakeTrailTip.tipID:
            // Wanted, not merely not ruled out: a list that has not loaded yet
            // could be an existing hiker's.
            guard creationTipsAreWanted, pillIsOffered else { return nil }
            self = .abovePill(tipID: id)
        case let id? where id == SearchThisAreaTip.tipID:
            // Only while nothing is pushed, though the pill stays with its
            // tab: a pushed screen may show a tip of its own, and a screen
            // never shows two at once.
            guard areaSearchIsIdle, pillIsOffered else { return nil }
            self = .underAreaSearch
        default:
            // The *Community* tab's tip is the sheet's: see
            // ``CommunityTabTipView``.
            return nil
        }
    }
}
