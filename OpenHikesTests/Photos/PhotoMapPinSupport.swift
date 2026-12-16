//
//  PhotoMapPinSupport.swift
//  OpenHikesTests
//
//  A whole hike's photographs on the map, said as the list they are: what
//  every claim in these suites is but a place's.
//

import Foundation
@testable import OpenHikes
import OpenHikesData

extension PhotoMapPinController {
    @discardableResult func attach(
        _ photos: [HikePhoto],
        depth: Int = 0,
        onOpen: @escaping (UUID) -> Void
    ) -> Int {
        attach(.hike(photos), depth: depth, onOpen: onOpen)
    }

    func update(_ photos: [HikePhoto], token: Int) {
        update(.hike(photos), token: token)
    }
}
