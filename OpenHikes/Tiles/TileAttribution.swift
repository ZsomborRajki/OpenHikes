//
//  TileAttribution.swift
//  OpenHikes
//
//  Who has to be credited for a tile source, and where each credit's license
//  lives. Not a plain string, because every provider here requires the credit
//  to be *linked*:
//
//  - OpenStreetMap's attribution guidelines require the license to be reachable
//    from the credit.
//  - Thunderforest: "Users of your site/application must have a working links
//    to www.thunderforest.com and www.openstreetmap.org/copyright".
//  - Stadia's terms forbid "obscuring or attempting to obscure any
//    attributions", and their attribution docs require the credit stay
//    "prominent".
//
//  The credits are not localized: each is worded the way its provider's terms
//  word it.
//

import Algorithms
import Foundation

/// The credits a tile source must display, in the order they must appear.
nonisolated struct TileAttribution: Hashable, Sendable {
    /// One credited party.
    struct Credit: Hashable, Sendable, Identifiable {
        /// The words that carry the link, e.g. `"Thunderforest"`.
        let title: String
        /// Text placed before ``title``, e.g. `"Maps ©"`, and never part of the
        /// link.
        let prefix: String
        /// The license or homepage the credit must reach. `nil` for Apple,
        /// whose base map MapKit credits with a **Legal** link of its own.
        let url: URL?
        /// The shortest naming of this party its licensor sanctions, for
        /// ``TileAttribution/compactText``. Defaults to ``title``.
        let compactTitle: String

        var id: String { title }

        /// The credit as one run of text, for anywhere a link cannot be drawn.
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
    /// The spoken form.
    var plainText: String {
        credits.map(\.plainText).joined(separator: ", ")
    }

    /// Whether anything here can be opened. False only for Apple's maps.
    var hasLinks: Bool {
        credits.contains { $0.url != nil }
    }

    /// The same parties, named once each behind a single `©`, for the line
    /// drawn *on the map*: `© Thunderforest, OpenStreetMap`.
    ///
    /// Only the decoration is dropped, never a party. The OSMF's guidelines
    /// permit a shortened credit for a space-constrained placement that stays
    /// "legible and understandable", and Thunderforest's terms name both
    /// parties.
    var compactText: String {
        "© " + credits.map(\.compactTitle).joined(separator: ", ")
    }

    /// The credits for a map drawn as `base` with `layer` over it: the map's
    /// first, then the layer's. `nil` only when there is neither.
    ///
    /// A credit the app cannot link, Apple's, is dropped, because MapKit's own
    /// **Legal** link stays on the map. A credit whose license another already
    /// reaches is the same party twice, and the map's own spelling wins,
    /// because a provider's terms can require it.
    static func drawn(base: Self?, layer: Self?) -> Self? {
        guard let layer else { return base }
        var reached = Set<URL>()
        let candidates = (base?.credits ?? []).filter { $0.url != nil } + layer.credits
        return Self(candidates.filter { credit in
            guard let url = credit.url else { return true }
            return reached.insert(url).inserted
        })
    }

    /// These credits, then every party in `previews` not already named, for
    /// *Map Modes*, which shows other sources' imagery beside the map it
    /// credits.
    ///
    /// A party is the same one twice when its license link is. Where any source
    /// requires OpenStreetMap's longer data credit, that wording wins, as
    /// Thunderforest's preview does. Apple's unlinked credit is kept, once: a
    /// snapshot carries no **Legal** link.
    func including(previews: [Self]) -> Self {
        let candidates = credits + previews.flatMap(\.credits)
        let needsDataCredit = candidates.contains(.openStreetMapData)
        return Self(candidates.uniqued(on: Self.identity(of:)).map { credit in
            needsDataCredit && credit == .openStreetMap ? .openStreetMapData : credit
        })
    }

    /// The line along the foot of *Map Modes*: `selected` and the layer over
    /// it, then every other source the sheet shows a picture of, the two
    /// *Hiking Routes* pictures included.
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
    // "OpenStreetMap" alone is the shortened form the OSM Foundation's
    // guidelines sanction for space-constrained placements, provided the credit
    // links to the copyright page.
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

    /// Stadia's attribution page adds this credit for every Stamen style.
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
    /// "Maps ©". Its compact form is the one ``openStreetMap`` uses.
    static let openStreetMapData = Self(
        title: "OpenStreetMap contributors",
        prefix: "Data ©",
        url: URL(string: "https://www.openstreetmap.org/copyright")!,
        compactTitle: "OpenStreetMap"
    )

    /// The style's landcover is derived from ESA WorldCover, which is CC BY
    /// 4.0: a credit to the dataset, linked to the license.
    static let esaWorldCover = Self(
        title: "ESA WorldCover",
        prefix: "©",
        url: URL(string: "https://creativecommons.org/licenses/by/4.0/")!
    )

    /// The Copernicus DEM's license asks for a notice worded as its own
    /// (``ElevationCredit/notice``), which *About* has whole. The line on the
    /// map has room for a name, linked to the product's page.
    static let copernicus = Self(
        title: ElevationCredit.sourceName,
        prefix: "©",
        url: ElevationCredit.productPage,
        compactTitle: "Copernicus"
    )

    // swiftlint:enable force_unwrapping

    static let apple = Self(title: "Apple", prefix: "Map data ©", url: nil)
}
