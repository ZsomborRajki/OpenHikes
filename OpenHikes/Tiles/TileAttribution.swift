//
//  TileAttribution.swift
//  OpenHikes
//
//  Who has to be credited for a tile source, and where each credit's licence
//  lives. Modelled rather than spelled as one string because every provider
//  here requires the credit to be *linked*, not merely present:
//
//  - OpenStreetMap's attribution guidelines require the licence to be
//    reachable from the credit.
//  - Thunderforest: "Users of your site/application must have a working links
//    to www.thunderforest.com and www.openstreetmap.org/copyright".
//  - Stadia's terms forbid "obscuring or attempting to obscure any
//    attributions", and their attribution docs require the credit stay
//    "prominent".
//
//  A plain `String` could satisfy none of that, which is what this replaces.
//
//  The credits are not localized, and deliberately so. Each is worded the way
//  its provider's terms word it — "Maps ©", "Data ©", "OpenStreetMap
//  contributors" — so translating one is a question for those terms rather
//  than for a translator (#1028).
//

import Algorithms
import Foundation

/// The credits a tile source must display, in the order they must appear.
nonisolated struct TileAttribution: Hashable, Sendable {
    /// One credited party.
    struct Credit: Hashable, Sendable, Identifiable {
        /// The words that carry the link, e.g. `"Thunderforest"`.
        let title: String
        /// Text placed before ``title``, e.g. `"Maps ©"`. Held separately so
        /// the copyright symbol is never part of the tappable region.
        let prefix: String
        /// The licence or homepage the credit must reach.
        ///
        /// `nil` for a party the app cannot link itself: Apple's base map is
        /// credited by MapKit's own **Legal** link, which is drawn by the map
        /// view and is not ours to reproduce.
        let url: URL?
        /// The shortest naming of this party its licensor sanctions, for the
        /// one placement that is genuinely space-constrained — see
        /// ``TileAttribution/compactText``. Defaults to ``title``, so a credit
        /// only carries one where a shorter form is actually permitted.
        let compactTitle: String

        var id: String { title }

        /// The credit as one run of text, for anywhere a link cannot be drawn
        /// — VoiceOver, a share sheet, an exported file.
        var plainText: String { "\(prefix) \(title)" }

        init(title: String, prefix: String, url: URL?, compactTitle: String? = nil) {
            self.title = title
            self.prefix = prefix
            self.url = url
            self.compactTitle = compactTitle ?? title
        }
    }

    let credits: [Credit]

    init(_ credits: [Credit]) {
        self.credits = credits
    }

    /// Every credit joined the way the providers write them in their own terms.
    /// This is the exact string the app displayed before the credits became
    /// linkable, and it stays the spoken form.
    var plainText: String {
        credits.map(\.plainText).joined(separator: ", ")
    }

    /// Whether anything here can actually be opened. False only for the system
    /// base map, whose single credit MapKit draws its own link for.
    var hasLinks: Bool {
        credits.contains { $0.url != nil }
    }

    /// The same parties, named once each behind a single `©`, for the credit
    /// line drawn *on the map*.
    ///
    /// Only the decoration is dropped, never a party: the OSMF's guidelines
    /// permit a shortened credit for a space-constrained placement but require
    /// it to stay "legible and understandable", and Thunderforest's terms name
    /// both parties outright. So `Maps © Thunderforest, Data © OpenStreetMap
    /// contributors` becomes `© Thunderforest, OpenStreetMap` — two names, two
    /// links, forty per cent of the width, and one line at most Dynamic Type
    /// sizes instead of three.
    ///
    /// ``plainText`` remains the canonical form and is what *Map Modes* draws and
    /// what VoiceOver speaks, both of which have the room. Every credit the app
    /// draws here is a copyright notice, which is what lets one symbol lead.
    var compactText: String {
        "© " + credits.map(\.compactTitle).joined(separator: ", ")
    }

    /// The credits for a map drawn as `base` with `layer` over it: the map's
    /// first, then the layer's.
    ///
    /// Two things are dropped, and neither is a party anyone is owed. A
    /// credit the app cannot link — Apple's — is credited by MapKit's own
    /// **Legal** link, which stays on the map whether or not a layer is drawn
    /// over it; without the layer it hides the line altogether (see
    /// ``hasLinks``), and with one, naming it beside the layer's links would
    /// be a second, unlinked copy of what MapKit already says. And a credit
    /// whose licence another already reaches is the same party twice: the
    /// layer credits OpenStreetMap, and so does every raster map here, under
    /// `©` or `Data ©`. The map's own spelling wins, because a provider's
    /// terms can require it.
    ///
    /// `nil` only when there is neither — no map resolved and no layer.
    static func drawn(base: Self?, layer: Self?) -> Self? {
        guard let layer else { return base }
        var reached = Set<URL>()
        let candidates = (base?.credits ?? []).filter { $0.url != nil } + layer.credits
        return Self(candidates.filter { credit in
            guard let url = credit.url else { return true }
            return reached.insert(url).inserted
        })
    }

    /// These credits, then every party in `previews` not already named — for
    /// a screen that shows other sources' imagery beside the map it credits.
    ///
    /// *Map Modes* is that screen: each of its map cards is drawn from its own
    /// source's tiles, or a MapKit snapshot, whichever map is selected, and a
    /// thumbnail of a provider's imagery is still its imagery. So the line
    /// under the cards credits all of them, not only the selected one.
    ///
    /// A party is the same one twice when its licence link is — the rule
    /// ``drawn(base:layer:)`` uses. Its first position is kept, but when any
    /// source requires OpenStreetMap's longer data credit, that wording wins:
    /// Thunderforest's preview needs it even when another map is selected.
    /// Apple's unlinked credit is kept, once: a snapshot carries no **Legal**
    /// link of its own, so on *Map Modes* nothing else names Apple.
    func including(previews: [Self]) -> Self {
        let candidates = credits + previews.flatMap(\.credits)
        let needsDataCredit = candidates.contains(.openStreetMapData)
        return Self(candidates.uniqued(on: Self.identity(of:)).map { credit in
            needsDataCredit && credit == .openStreetMap ? .openStreetMapData : credit
        })
    }

    /// The line along the foot of *Map Modes*: `selected` and the layer
    /// over it, as the map's own line credits them, then every other source
    /// the sheet shows a picture of — each of `cards`, and the two *Hiking
    /// Routes* pictures, which are OpenStreetMap's map with and without the
    /// layer over it, whichever of them is chosen.
    static func mapModes(selected: TileProvider, showsHikingRoutes: Bool, cards: [TileProvider]) -> Self {
        let routesPictures = [TileProvider.openStreetMap.attribution, TileLayer.hikingRoutes.attribution]
        let pictured = cards.map(\.attribution) + routesPictures
        let drawn = drawn(
            base: selected.attribution,
            layer: TileLayer.shown(isOn: showsHikingRoutes)?.attribution
        ) ?? selected.attribution
        return drawn.including(previews: pictured)
    }

    private static func identity(of credit: Credit) -> String {
        credit.url?.absoluteString ?? credit.title
    }
}

nonisolated extension TileAttribution.Credit {
    // Force-unwrapped deliberately: these are compile-time constants, and a
    // typo in one should fail the attribution tests immediately rather than
    // silently drop the licence link a provider's terms require.
    // swiftlint:disable force_unwrapping
    // "OpenStreetMap" alone (rather than "OpenStreetMap contributors") is the
    // shortened form the OSM Foundation's attribution guidelines explicitly
    // sanction for space-constrained placements, provided the credit still
    // links to the copyright page — which this one does.
    static let openStreetMap = Self(
        title: "OpenStreetMap",
        prefix: "©",
        url: URL(string: "https://www.openstreetmap.org/copyright")!
    )

    static let stadiaMaps = Self(
        title: "Stadia Maps",
        prefix: "©",
        url: URL(string: "https://stadiamaps.com/")!
    )

    /// Stadia's attribution page adds this credit for every Stamen style,
    /// alongside its own, OpenMapTiles' and OpenStreetMap's.
    static let stamenDesign = Self(
        title: "Stamen Design",
        prefix: "©",
        url: URL(string: "https://stamen.com/")!
    )

    static let openMapTiles = Self(
        title: "OpenMapTiles",
        prefix: "©",
        url: URL(string: "https://openmaptiles.org/")!
    )

    static let thunderforest = Self(
        title: "Thunderforest",
        prefix: "Maps ©",
        url: URL(string: "https://www.thunderforest.com")!
    )

    /// Thunderforest requires the OSM credit to read "Data ©" beside its own
    /// "Maps ©", which is why this exists alongside ``openStreetMap``.
    ///
    /// Its compact form drops "contributors" rather than the party: that is
    /// the shortening the OSMF's guidelines sanction for a space-constrained
    /// placement, provided the credit still links to the copyright page — and
    /// it is the same form ``openStreetMap`` above already uses.
    static let openStreetMapData = Self(
        title: "OpenStreetMap contributors",
        prefix: "Data ©",
        url: URL(string: "https://www.openstreetmap.org/copyright")!,
        compactTitle: "OpenStreetMap"
    )

    /// The landcover the OpenStreetMap style draws at its widest zooms is
    /// Daylight's, derived from ESA WorldCover, which is CC BY 4.0: a credit
    /// to the dataset, linked to the licence (Protomaps' `LICENSE_DATA.md`).
    static let esaWorldCover = Self(
        title: "ESA WorldCover",
        prefix: "©",
        url: URL(string: "https://creativecommons.org/licenses/by/4.0/")!
    )

    /// The heights a map's relief is shaded from are the Copernicus DEM's,
    /// whose licence asks for a notice wherever the data is given on, worded
    /// as its own (``ElevationCredit/notice``). The line on the map has room
    /// for a name, linked to the product's page; *About* has the notice
    /// whole.
    static let copernicus = Self(
        title: ElevationCredit.sourceName,
        prefix: "©",
        url: ElevationCredit.productPage,
        compactTitle: "Copernicus"
    )

    // swiftlint:enable force_unwrapping

    static let apple = Self(title: "Apple", prefix: "Map data ©", url: nil)
}
