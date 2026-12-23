//
//  CommonsAuthorBudget.swift
//  OpenHikes
//
//  The per-photographer rule, for photographs along a route and over an area
//  alike: see ``CommonsTrailPhotos/perAuthorLimit``.
//

import Foundation

nonisolated enum CommonsAuthorBudget {
    /// `ordered` split into each photographer's first
    /// ``CommonsTrailPhotos/perAuthorLimit``, which compete for a place first,
    /// and the rest. A photograph `author` names nobody for is never held back.
    /// Both halves keep `ordered`'s order.
    static func partition<Photo>(
        _ ordered: [Photo],
        author: (Photo) -> String?
    ) -> (preferred: [Photo], heldBack: [Photo]) {
        var taken: [String: Int] = [:]
        var preferred: [Photo] = []
        var heldBack: [Photo] = []
        for photo in ordered {
            guard let name = author(photo) else {
                preferred.append(photo)
                continue
            }
            let count = taken[name, default: 0]
            if count < CommonsTrailPhotos.perAuthorLimit {
                taken[name] = count + 1
                preferred.append(photo)
            } else {
                heldBack.append(photo)
            }
        }
        return (preferred, heldBack)
    }
}
