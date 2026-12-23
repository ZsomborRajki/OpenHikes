//
//  OfflineCountryOffer+Title.swift
//  OpenHikes
//
//  The words of an offer on a downloaded area's row. Each is a whole sentence
//  in the catalog, because one put together from the switches' names could not
//  be ordered or declined in translation. Here rather than in the row, which is
//  body code no hosted suite runs (`OfflineCountryOfferTitleTests`).
//

import Foundation

extension OfflineCountryOffer {
    var additionTitle: String {
        let size = OfflineCountryRow.bytes(byteCount)
        return if extras == [.detail, .elevation] {
            String(localized: "Add Extra Detail and Elevation Data · \(size)")
        } else if extras == .elevation {
            String(localized: "Add Elevation Data · \(size)")
        } else {
            String(localized: "Add Extra Detail · \(size)")
        }
    }

    var removalTitle: String {
        let size = OfflineCountryRow.bytes(byteCount)
        return if extras == [.detail, .elevation] {
            String(localized: "Remove Extra Detail and Elevation Data · \(size)")
        } else if extras == .elevation {
            String(localized: "Remove Elevation Data · \(size)")
        } else {
            String(localized: "Remove Extra Detail · \(size)")
        }
    }
}
