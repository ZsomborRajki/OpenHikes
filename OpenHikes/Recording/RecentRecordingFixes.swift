//
//  RecentRecordingFixes.swift
//  OpenHikes
//
//  The last stretch of the walk the recorder accepted, so that a photograph is
//  put where the hiker stood at its shutter. The camera hands a picture over
//  at Use Photo, which can be minutes of walking later: see
//  ``CameraCaptureMetadata``.
//
//  A shutter further back than ``retention`` is not answered
//  (``PhotoTrailAnchor/recordingCoordinate(atShutter:recent:latest:)``),
//  because the oldest fix kept would otherwise pass for the start of the walk.

import DequeModule
import Foundation

nonisolated struct RecentRecordingFixes: Sendable {
    /// How far behind the newest fix the oldest one kept may be: far longer
    /// than anyone leaves the camera's review screen up, and a few hundred
    /// kilobytes at a fix a second.
    static let retention: TimeInterval = 30 * 60

    /// Oldest first, drained from the front as the walk goes on.
    private var storage: Deque<RecordingPoint> = []

    /// The fixes kept, oldest first. A copy, made once per photo.
    var points: [RecordingPoint] { Array(storage) }

    /// Adds a fix the recorder has just accepted, and lets go of the ones out
    /// of range.
    ///
    /// The `.resumed` flag travels with its fix, so a pause between two kept
    /// fixes is still one to ``HikePhotoTimeline``.
    mutating func append(_ point: RecordingPoint) {
        storage.append(point)
        let horizon = point.timestamp.addingTimeInterval(-Self.retention)
        while let oldest = storage.first, oldest.timestamp < horizon {
            storage.removeFirst()
        }
    }

    /// Starts again from a walk rebuilt from the journal — a recovery, or a
    /// merge of the widget's fixes.
    mutating func replace(with walk: [RecordingPoint]) {
        storage = []
        guard let newest = walk.last else { return }
        let horizon = newest.timestamp.addingTimeInterval(-Self.retention)
        storage.append(contentsOf: walk.drop(while: { $0.timestamp < horizon }))
    }

    mutating func removeAll() {
        storage = []
    }
}
