//
//  ElevationCredit.swift
//  OpenHikes
//
//  What the license of the heights asks to be said, word for word: the
//  Copernicus DEM's GLO-30, under the license its tiles ship with
//  (`INFO/eula_F.pdf`). Article 6 binds anybody who gives the data on, as the
//  tile server and the app do:
//
//  - (b) Adapted data, as a square in whole meters is, carries
//    ``ElevationCredit/notice``. The archive's metadata carries it, and *About*
//    in Settings shows it, linked to the product's page.
//  - (c) A legal notice covering it carries ``ElevationCredit/liability``, "or
//    its translation in any language": the terms, in every language they are
//    published in, which the OpenHikes Web repository's documents test holds to
//    both sentences.
//  - (d) Nothing may suggest that Copernicus or Airbus endorses the app.
//
//  Neither sentence is localized here, because it is the licensor's wording.
//
//  Also compiled by `Scripts/trail-cells.sh`, which writes
//  ``ElevationCredit/notice`` into the archive: imports Foundation only.
//

import Foundation

nonisolated enum ElevationCredit {
    /// Article 6(b)'s notice, for data adapted from the Copernicus DEM.
    static let notice = """
        produced using Copernicus WorldDEM-30 © DLR e.V. 2010-2014 and © Airbus Defence and Space GmbH \
        2014-2018 provided under COPERNICUS by the European Union and ESA; all rights reserved
        """

    /// Article 6(c)'s sentence, for the terms.
    static let liability = """
        The organisations in charge of the Copernicus programme by law or by delegation do not incur any \
        liability for any use of the Copernicus WorldDEM-30
        """

    /// The source's short name, for a caption: "Elevation from Copernicus DEM."
    static let sourceName = "Copernicus DEM"

    /// The product's page, which the credit links to.
    static let productPage = URL(
        string: "https://dataspace.copernicus.eu/explore-data/data-collections/copernicus-contributing-missions/collections-description/COP-DEM"
    )!
}
