//
//  SharedStore.swift
//  OpenHikesShared
//
//  Reads and writes everything the app and the widget share through the App
//  Group container: the trail snapshots, the library's catalogue, the weather
//  reading, the live recording with its pending widget fixes, and the
//  rendered basemaps. The same code runs in OpenHikes and OpenWidgetExtension.
//
//  Without a container a read answers nothing and a write or a removal does
//  nothing, so a target whose App Group is not wired up runs without a widget.
//  Only the recording's calls throw, because a fix that was never kept is data
//  loss. A file that is there and cannot be used also reads as nothing, and is
//  reported through ``SharedStoreDiagnostic``.
//

import Foundation

public enum SharedStore {
    public static let appGroupID = "group.tappium.com.OpenHikes"

    /// An installed build's files carry these names, so a rename loses them.
    private enum File {
        static let trail = "trail-snapshot.json"
        static let catalog = "hike-catalogue.json" // swiftlint:disable:this american_spelling_in_copy
        static let recording = "recording-snapshot.json"
        static let weather = "weather-reading.json"

        static func ofHike(_ hikeID: UUID) -> String { "\(hikeID.uuidString).json" }
    }

    /// The folders with a file for each hike, and the images' own.
    private enum Directory {
        static let trails = "trail-snapshots"
        static let basemapSets = "basemap-sets"
        static let basemapImages = "basemaps"
    }

    /// Where a suite points the store. Without it a suite writes into, and
    /// deletes from, an installed build's container: in the unsigned process
    /// of `swift test` the system's lookup answers with the real path.
    ///
    /// A closure, so that "no container" can be told from "not overridden",
    /// and in a struct because Swift 6.2 miscompiled a function-typed
    /// `@TaskLocal` in Release: binding one crashed. Run the Release tests
    /// before unwrapping it.
    struct ContainerOverride: Sendable {
        let resolve: @Sendable () -> URL?

        init(_ resolve: @escaping @Sendable () -> URL?) {
            self.resolve = resolve
        }
    }

    @TaskLocal static var containerOverride: ContainerOverride?

    /// The container's root, for the files another type keeps there.
    public static func appGroupContainerURL() -> URL? {
        if let containerOverride { return containerOverride.resolve() }
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID)
    }

    // MARK: The selected trail

    public static func load() -> SharedTrailSnapshot? {
        read(url(File.trail))
    }

    /// Files the snapshot under its hike as well, so a widget pinned to the
    /// selected hike never draws a staler copy than one that follows the
    /// selection.
    public static func save(_ snapshot: SharedTrailSnapshot) {
        saveTrailSnapshot(snapshot)
        write(snapshot, to: File.trail)
    }

    /// Removes the selected trail's snapshot alone. A widget pinned to that
    /// trail still draws it, so what the hikes have of their own goes only
    /// through the prunes and the clears that name a hike.
    public static func clear() {
        remove(url(File.trail))
    }

    // MARK: The hike catalogue

    /// Every saved hike, for a process that has no store to ask: empty rather
    /// than `nil` where there is nothing to read, since a picker draws both
    /// the same.
    public static func loadHikeCatalog() -> SharedHikeCatalog {
        readUnversioned(url(File.catalog)) ?? .empty
    }

    public static func saveHikeCatalog(_ catalog: SharedHikeCatalog) {
        write(catalog, to: File.catalog)
    }

    // MARK: Per-hike trail snapshots

    /// The snapshot for one hike, or `nil` where this device keeps none, which
    /// is ordinary: only the trails something shows have one.
    public static func loadTrailSnapshot(for hikeID: UUID) -> SharedTrailSnapshot? {
        let snapshot: SharedTrailSnapshot? = read(url(File.ofHike(hikeID), in: Directory.trails))
        return snapshot?.hikeID == hikeID ? snapshot : nil
    }

    /// Whether one hike has a snapshot, without reading it: the app asks for
    /// every pinned trail each time it comes to the front.
    public static func hasTrailSnapshot(for hikeID: UUID) -> Bool {
        url(File.ofHike(hikeID), in: Directory.trails).map { FileManager.default.fileExists(atPath: $0.path) } ?? false
    }

    public static func saveTrailSnapshot(_ snapshot: SharedTrailSnapshot) {
        write(snapshot, to: File.ofHike(snapshot.hikeID), in: Directory.trails)
    }

    /// Deletes every per-hike snapshot except these. An empty set deletes them
    /// all, so a caller that does not know what is pinned must not ask.
    public static func pruneTrailSnapshots(keeping hikeIDs: Set<UUID>) {
        prune(Directory.trails, keeping: hikeIDs)
    }

    /// Removes one hike's snapshot, for a hike that is deleted.
    public static func clearTrailSnapshot(for hikeID: UUID) {
        remove(url(File.ofHike(hikeID), in: Directory.trails))
    }

    // MARK: Weather

    /// The temperature the app's badge was last showing, however old: the
    /// renderer asks ``SharedWeatherReading/isExpired(asOf:)`` against the
    /// date its entry is built for.
    public static func loadWeatherReading() -> SharedWeatherReading? {
        read(url(File.weather))
    }

    public static func saveWeatherReading(_ reading: SharedWeatherReading) {
        write(reading, to: File.weather)
    }

    public static func clearWeatherReading() {
        remove(url(File.weather))
    }

    // MARK: Live recording

    public static func loadRecording() -> SharedRecordingSnapshot? {
        read(url(File.recording))
    }

    public static func saveRecording(_ snapshot: SharedRecordingSnapshot) throws {
        let (store, recordingURL) = try recordingStore()
        try store.saveRecording(snapshot, to: recordingURL)
    }

    public static func clearRecording(sessionID: UUID? = nil) throws {
        let (store, recordingURL) = try recordingStore()
        try store.clearRecordingState(recordingURL: recordingURL, sessionID: sessionID)
    }

    @discardableResult public static func appendPendingRecordingFix(_ fix: SharedRecordingFix) throws -> Bool {
        let (store, recordingURL) = try recordingStore()
        return try store.append(fix, validatingRecordingAt: recordingURL)
    }

    public static func loadPendingRecordingFixes() throws -> [SharedRecordingFix] {
        try recordingStore().store.load()
    }

    public static func removePendingRecordingFixes(ids: Set<UUID>) throws {
        try recordingStore().store.remove(ids: ids)
    }

    public static func claimRecordingWidgetSample(
        sessionID: UUID,
        minimumInterval: TimeInterval,
        at date: Date = .now
    ) throws -> Bool {
        try recordingStore().store.claimSample(sessionID: sessionID, at: date, minimumInterval: minimumInterval)
    }

    public static func clearPendingRecordingFixes(sessionID: UUID? = nil) throws {
        try recordingStore().store.clear(sessionID: sessionID)
    }

    private static func recordingStore() throws -> (store: PendingRecordingFixStore, recordingURL: URL) {
        guard let container = appGroupContainerURL() else { throw SharedRecordingStoreError.containerUnavailable }
        return (PendingRecordingFixStore(directory: container), container.appendingPathComponent(File.recording))
    }

    // MARK: Basemaps

    /// The rendered basemaps for `hikeID`, or `nil` where it has none that can
    /// be read.
    public static func loadBasemapSet(for hikeID: UUID) -> TrailBasemapSet? {
        let set: TrailBasemapSet? = readUnversioned(url(File.ofHike(hikeID), in: Directory.basemapSets))
        return set?.hikeID == hikeID ? set : nil
    }

    public static func saveBasemapSet(_ set: TrailBasemapSet) {
        write(set, to: File.ofHike(set.hikeID), in: Directory.basemapSets)
    }

    /// Raw image bytes for a ``TrailBasemap/fileName``, or `nil` if the file
    /// is gone, in which case the widget draws the line alone.
    public static func basemapImageData(named fileName: String) -> Data? {
        url(fileName, in: Directory.basemapImages).flatMap { try? Data(contentsOf: $0) }
    }

    /// Whether every image a set names is still on disk, which the renderer
    /// asks before it takes its work as done. A set that names none is not.
    public static func hasAllBasemapImages(in set: TrailBasemapSet) -> Bool {
        guard let folder = url(Directory.basemapImages), !set.images.isEmpty else { return false }
        return set.images.allSatisfy { image in
            FileManager.default.fileExists(atPath: folder.appendingPathComponent(image.fileName).path)
        }
    }

    /// Writes one rendered image, and returns whether it landed, so that a set
    /// never names one that did not.
    @discardableResult public static func writeBasemapImage(_ data: Data, named fileName: String) -> Bool {
        writeBytes(data, to: fileName, in: Directory.basemapImages)
    }

    /// Deletes every set and image that belongs to none of `hikeIDs`, an image
    /// no trail owns included.
    public static func pruneBasemaps(keeping hikeIDs: Set<UUID>) {
        prune(Directory.basemapSets, keeping: hikeIDs)
        removeBasemapImages { _, owner in owner.map(hikeIDs.contains) != true }
    }

    /// Deletes the images of `set`'s trail that `set` does not name: the ones
    /// a re-render superseded.
    public static func pruneBasemapImages(supersededBy set: TrailBasemapSet) {
        let kept = Set(set.images.map(\.fileName))
        removeBasemapImages { name, owner in owner == set.hikeID && !kept.contains(name) }
    }

    /// Removes one trail's set and images, for a hike that is deleted.
    public static func clearBasemaps(for hikeID: UUID) {
        remove(url(File.ofHike(hikeID), in: Directory.basemapSets))
        removeBasemapImages { _, owner in owner == hikeID }
    }

    /// Deletes exactly `fileNames`, for a render that wrote images and was
    /// then abandoned. Unlike a prune, it is safe while another render writes.
    public static func removeBasemapImages(named fileNames: Set<String>) {
        for name in fileNames { remove(url(name, in: Directory.basemapImages)) }
    }

    public static func clearBasemaps() {
        remove(url(Directory.basemapSets))
        remove(url(Directory.basemapImages))
    }

    /// Deletes the images `isRemoved` picks by name and owner: the trail whose
    /// id the name starts with, or `nil` where it starts with none.
    private static func removeBasemapImages(where isRemoved: (_ name: String, _ owner: UUID?) -> Bool) {
        for file in files(in: Directory.basemapImages) {
            let name = file.lastPathComponent
            let owner = UUID(uuidString: String(name.prefix(UUID().uuidString.count)))
            if isRemoved(name, owner) { remove(file) }
        }
    }

    // MARK: Files

    private static func url(_ name: String, in directory: String? = nil) -> URL? {
        let container = appGroupContainerURL()
        guard let directory else { return container?.appendingPathComponent(name) }
        return container?.appendingPathComponent(directory, isDirectory: true).appendingPathComponent(name)
    }

    private static func files(in directory: String) -> [URL] {
        guard let folder = url(directory) else { return [] }
        return (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
    }

    /// The payload at `url` if it is the current format's. A file that is
    /// missing or cannot be read off the disk is not reported.
    private static func read<Payload: SharedPayload>(_ url: URL?) -> Payload? {
        guard let url, let data = try? Data(contentsOf: url) else { return nil }
        let file = url.lastPathComponent
        do throws(SharedPayloadReadFailure) {
            return try Payload.decodeCurrentFormat(from: data)
        } catch {
            switch error {
            case let .unsupportedVersion(found, supported):
                SharedStoreDiagnostics.report(
                    .unsupportedSchemaVersion(file: file, found: found, supported: supported)
                )
            case let .malformed(detail):
                SharedStoreDiagnostics.report(.decodeFailed(file: file, detail: detail))
            }
            return nil
        }
    }

    /// For a payload that is derived and so carries no version: the app writes
    /// it again, where a snapshot would leave the widget blank. Reported all
    /// the same, because a set that never decodes is rendered again on every
    /// reload.
    private static func readUnversioned<Payload: Decodable>(_ url: URL?) -> Payload? {
        guard let url, let data = try? Data(contentsOf: url) else { return nil }
        do {
            return try JSONDecoder().decode(Payload.self, from: data)
        } catch {
            SharedStoreDiagnostics.report(
                .decodeFailed(file: url.lastPathComponent, detail: SharedStoreDiagnostics.describe(error))
            )
            return nil
        }
    }

    private static func write(_ payload: some Encodable, to name: String, in directory: String? = nil) {
        guard let data = try? JSONEncoder().encode(payload) else { return }
        writeBytes(data, to: name, in: directory)
    }

    /// Atomic, because the other process can read the file at any moment.
    @discardableResult private static func writeBytes(_ data: Data, to name: String, in directory: String?) -> Bool {
        guard let url = Self.url(name, in: directory) else { return false }
        if let folder = directory.flatMap({ Self.url($0) }) {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        return (try? data.write(to: url, options: .atomic)) != nil
    }

    private static func remove(_ url: URL?) {
        if let url { try? FileManager.default.removeItem(at: url) }
    }

    /// Deletes everything in `directory` that is not one of these hikes' files.
    private static func prune(_ directory: String, keeping hikeIDs: Set<UUID>) {
        let kept = Set(hikeIDs.map(File.ofHike))
        for file in files(in: directory) where !kept.contains(file.lastPathComponent) { remove(file) }
    }
}
