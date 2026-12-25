//
//  DeletedHikeLinks.swift
//  OpenHikesData
//
//  A hike deleted on this device, whose links are to be stopped. The app's
//  `HikeLinkSharing` argues the flow.
//
//  Written by `HikeDeletion` in the deletion's own save, so a refused save
//  takes it back with the rest. Every deleted hike leaves one, linked or not,
//  because the row of a link made on another device can arrive here after the
//  deletion.
//
//  Unmirrored, because only the device that made the deletion stops the links:
//  another can hold a link's row before the hike it belongs to has reached it,
//  and would read a live link as an orphan.
//

import Foundation
import SwiftData

@Model
public final class DeletedHikeLinks {
    #Index<DeletedHikeLinks>([\.hikeID])

    public var hikeID: UUID
    /// `nil` in an earlier build's note, until `HikeLinkSharing` dates it.
    public var deletedAt: Date?

    public init(hikeID: UUID, deletedAt: Date) {
        self.hikeID = hikeID
        self.deletedAt = deletedAt
    }
}
