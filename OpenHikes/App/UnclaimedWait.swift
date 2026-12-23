//
//  UnclaimedWait.swift
//  OpenHikes
//
//  How long the launch sweeps have found something with no hike to claim it.
//
//  A hike that is missing is not proof that it was deleted. Signing out of
//  iCloud takes every synced row off the device, and a launch after signing in
//  again has none until the import has brought them back. So what cannot be
//  made again goes only once the sweeps have found it unclaimed for
//  ``beforeDeleting``, and one claim in between starts it over.
//

import Foundation
import os

nonisolated struct UnclaimedWait: Sendable {
    static let beforeDeleting: TimeInterval = 30 * 24 * 60 * 60
    /// The most one sweep adds, however long ago the last one was. The launch
    /// that ends a long absence can be the first after signing in again, and a
    /// clock can be wrong. One put back starts the wait over, or correcting it
    /// would count the same days twice.
    static let longestStep: TimeInterval = 7 * 24 * 60 * 60

    private struct Sighting: Codable {
        var last: Date
        var waited: TimeInterval = 0

        func again(at now: Date) -> Self {
            guard now >= last else { return Self(last: now) }
            return Self(last: now, waited: waited + min(now.timeIntervalSince(last), UnclaimedWait.longestStep))
        }
    }

    /// Where the sightings are kept, on this device alone. A file that cannot
    /// be read starts every wait over, which deletes nothing.
    let file: URL

    /// Writes down that a sweep found `unclaimed` now, and forgets the rest.
    ///
    /// - Returns: The ones whose wait is over: none when it could not be written
    ///   down, which starts every wait over. What was there before may name
    ///   something claimed since.
    func over(for unclaimed: Set<String>, at now: Date) -> Set<String> {
        guard !unclaimed.isEmpty else {
            try? FileManager.default.removeItem(at: file)
            return []
        }
        let earlier = (try? Data(contentsOf: file))
            .flatMap { try? JSONDecoder().decode([String: Sighting].self, from: $0) } ?? [:]
        var sightings: [String: Sighting] = [:]
        for name in unclaimed {
            sightings[name] = earlier[name]?.again(at: now) ?? Sighting(last: now)
        }
        do {
            try JSONEncoder().encode(sightings).write(to: file, options: .atomic)
        } catch {
            OpenHikesModel.sweepLogger.error(
                "Could not keep what a sweep found unclaimed: \(error.localizedDescription, privacy: .public)"
            )
            try? FileManager.default.removeItem(at: file)
            return []
        }
        return Set(sightings.filter { $0.value.waited >= Self.beforeDeleting }.keys)
    }
}
