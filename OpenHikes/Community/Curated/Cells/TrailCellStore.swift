//
//  TrailCellStore.swift
//  OpenHikes
//
//  The pre-built squares this device has fetched, kept on disk, so that a
//  second search of a valley asks nothing and works with no signal.
//
//  A square with nothing in it is kept too, or every search beside a lake would
//  ask for it again.
//

import Foundation

nonisolated struct TrailCellStore: Sendable {
    /// One widest search (``TrailCellLibrary/maximumCellsPerSearch``) and more:
    /// with fewer, a search would push out squares it had just kept.
    ///
    /// Hungary's median square is 5 KB and its largest 168 KB, and a third more
    /// as a file here. On the densest ground measured, around Stuttgart, 500
    /// files would be about 50 MB.
    static let maximumFiles = 500

    static func defaultDirectory() -> URL? {
        OverpassCache.folder("TrailCells")
    }

    private let files: OverpassFileStore<Data>

    init(directory: URL, maximumFiles: Int = Self.maximumFiles, clock: @escaping @Sendable () -> Date) {
        files = OverpassFileStore(directory: directory, maximumFiles: maximumFiles, clock: clock)
    }
}

nonisolated extension TrailCellStore {
    func bytes(ofCellNamed name: String) -> Data? {
        files.value(named: name)
    }

    /// The square named `name`, and when it was fetched.
    func cell(named name: String) -> OverpassFileEntry<Data>? {
        files.entry(named: name)
    }

    func save(_ cells: [(name: String, bytes: Data)]) {
        files.save(cells.map { (name: $0.name, value: $0.bytes) })
    }
}
