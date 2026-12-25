//
//  Prune.swift
//  trail-cells
//
//  Taking a set of squares out of the public database once no installed
//  build reads it there.
//
//  The app reads every set from the tile server (`SquareArchive.swift`), and
//  the records are for the builds that ask for them by name, 1.5 to 1.7. A
//  production record type cannot be deleted, so the two types stay there,
//  empty.
//
//  In this order, so that a prune that stops part of the way can be run again:
//
//  1. The manifest is made to say the squares are not the whole world. A build
//     that reads it then asks Overpass, rather than reading a deleted square as
//     ground with nothing on it and keeping that for thirty days. Its
//     hiking-routes layer draws nothing from then on.
//  2. Every square the manifest lists is deleted. The manifest is the only list
//     of them: the record type has no index (see `CommunitySchema`).
//  3. The manifest is deleted last, so there is still a list to carry on from.
//
//  A name the manifest lists that is not one of its own set's squares is left
//  alone. A set with no manifest changes nothing.
//

import Foundation

enum Prune {
    /// What a prune will do.
    struct Plan: Equatable {
        /// Whether the manifest is first made to say the squares are not the
        /// whole world: it says they are.
        var endsTheWorld = false
        /// The squares that have a record, by name.
        var delete: [String] = []
        /// How many names the manifest lists that are not the set's squares.
        var foreign = 0
        /// Whether there is a manifest to delete last.
        var deletesManifest = false
    }

    /// The sets by the names the command takes: the tile server's list names
    /// for the three that have one, and the trail graph's.
    static let datasets: [String: Dataset] = [
        SquareArchive.trails.listName: .dayHikes,
        SquareArchive.routes.listName: .hikingRoutes,
        SquareArchive.places.listName: .places,
        BuildManifest.legacyGraphKind: .trailGraph,
    ]

    static func plan(remote: Remote, dataset: Dataset) -> Plan {
        var plan = Plan()
        guard remote.manifestExists else { return plan }
        let present = Set(remote.digests.keys)
        plan.endsTheWorld = remote.complete
        plan.delete = present.filter(dataset.owns).sorted()
        plan.foreign = remote.listed.union(present).filter { !dataset.owns($0) }.count
        plan.deletesManifest = true
        return plan
    }

    static func run(_ options: inout Options) async throws {
        let isDryRun = options.flag("--dry-run")
        let isConfirmed = options.flag("--yes")
        let savedRemote = try options.value("--against")
        let target = try PublicDatabase.Target(&options)
        // The script tests plan against a saved state without a key or a connection.
        let database = savedRemote == nil ? try target.database(&options) : nil
        let setName = try options.positional("a set: \(datasets.keys.sorted().joined(separator: ", "))")
        try options.finish()
        guard let dataset = datasets[setName] else {
            throw UsageError(description: "'\(setName)' is not a set of squares: "
                + "\(datasets.keys.sorted().joined(separator: ", ")).")
        }
        let manifest = dataset.manifestRecordName

        let remote: Remote
        if let savedRemote {
            guard isDryRun else { throw UsageError(description: "--against only plans; pass --dry-run.") }
            remote = try JSONDecoder().decode(Remote.self, from: Data(contentsOf: URL(fileURLWithPath: savedRemote)))
        } else if let database {
            remote = try await remoteState(of: database, manifest: manifest)
        } else {
            return
        }

        let plan = plan(remote: remote, dataset: dataset)
        let place = "\(target.container), \(target.environment), \(manifest)"
        guard plan.deletesManifest else {
            print("\(place): there is no manifest, so no list of squares to delete. Nothing was changed.")
            return
        }
        print("\(place): \(plan.delete.count) squares to delete, then the manifest.")
        if plan.foreign > 0 {
            print("Leaving alone \(plan.foreign) records \(manifest) lists that are not its squares.")
        }
        print(plan.endsTheWorld
            ? "Before any square is deleted, the manifest is made to say the squares are no longer the whole "
                + "world, so the builds that read them \(dataset.withoutTheWorld)."
            : "The manifest already says the squares are not the whole world.")
        guard !isDryRun, let database else {
            print("Dry run: nothing was changed.")
            return
        }
        try confirm(in: database.environment, isConfirmed: isConfirmed)
        try await apply(plan, manifest: manifest, to: database)
        print("Done: deleted \(plan.delete.count) squares and \(manifest).")
    }

    private static let squaresPerRequest = 1000

    private static func apply(_ plan: Plan, manifest: String, to database: PublicDatabase) async throws {
        if plan.endsTheWorld {
            // An update, so the list of names stays where the next run, if
            // this one stops, reads it.
            try check(try await database.modify([
                Operation(
                    operationType: "forceUpdate",
                    record: Operation.Record(
                        recordType: CommunitySchema.trailManifestType,
                        recordName: manifest,
                        fields: [CommunitySchema.TrailManifest.complete: .init(value: 0)]
                    )
                ),
            ]), while: "marking the manifest")
            print("marked \(manifest) as not the whole world")
        }
        var deleted = 0
        for batch in plan.delete.chunked(into: squaresPerRequest) {
            try check(try await database.modify(batch.map { name in
                Operation(operationType: "forceDelete", record: Operation.Record(recordName: name))
            }), while: "deleting squares")
            deleted += batch.count
            print("deleted \(deleted) of \(plan.delete.count)")
        }
        try check(try await database.modify([
            Operation(operationType: "forceDelete", record: Operation.Record(recordName: manifest)),
        ]), while: "deleting the manifest")
    }

    private static func check(_ refused: [String: String], while what: String) throws {
        guard let first = refused.sorted(by: { $0.key < $1.key }).first else { return }
        throw CloudKitError(description: "\(refused.count) records were refused while \(what); the first is "
            + "\(first.key) — \(first.value). What was deleted before this stays deleted, and running the "
            + "prune again carries on from there.")
    }

    /// Production is changed only by somebody who said so: with `--yes`, or
    /// by typing the word at a terminal.
    private static func confirm(in environment: String, isConfirmed: Bool) throws {
        guard environment == "production", !isConfirmed else { return }
        guard isatty(STDIN_FILENO) != 0 else {
            throw UsageError(description: "changing production needs --yes when nobody is at the terminal.")
        }
        print("This changes PRODUCTION, which builds 1.5 to 1.7 read. "
            + "Type production to go on: ", terminator: "")
        guard readLine() == "production" else {
            throw CloudKitError(description: "not confirmed; nothing was changed.")
        }
    }
}

// MARK: - Reading what is there

extension Prune {
    enum Dataset {
        case dayHikes
        case hikingRoutes
        case places
        case trailGraph

        var manifestRecordName: String {
            switch self {
            case .dayHikes: TrailCellGrid.manifestRecordName
            case .hikingRoutes: RouteSquareGrid.manifestRecordName
            case .places: PlaceSquareGrid.manifestRecordName
            case .trailGraph: TrailGraphSquareGrid.manifestRecordName
            }
        }

        /// Whether `name` is one of this set's squares: a name its own grid
        /// reads back as one.
        func owns(_ name: String) -> Bool {
            switch self {
            case .dayHikes: TrailCellGrid.cell(named: name) != nil
            case .hikingRoutes: RouteSquareGrid.square(named: name) != nil
            case .places: PlaceSquareGrid.square(named: name) != nil
            case .trailGraph: TrailGraphSquareGrid.square(named: name) != nil
            }
        }

        /// What the app does once these squares are not the whole world.
        var withoutTheWorld: String {
            switch self {
            case .dayHikes: "send every search back to Overpass"
            case .hikingRoutes: "leave the hiking-routes layer drawing nothing"
            case .places: "send every place search back to Overpass"
            case .trailGraph: "send every trail graph region back to Overpass"
            }
        }
    }

    struct Remote: Decodable {
        var manifestExists = false
        /// Whether the manifest there says the squares are the whole world.
        var complete = false
        /// The record names the manifest there lists.
        var listed: Set<String> = []
        /// The digest of every square that has a record, by record name.
        var digests: [String: String] = [:]
    }

    static func remoteState(of database: PublicDatabase, manifest manifestName: String) async throws -> Remote {
        var remote = Remote()
        let manifestAnswer = try await database.lookup(
            [manifestName],
            desiredKeys: [CommunitySchema.TrailManifest.complete, CommunitySchema.TrailManifest.cells]
        )[manifestName]
        switch manifestAnswer {
        case .found(let fields):
            remote.manifestExists = true
            if case .number(let complete) = fields[CommunitySchema.TrailManifest.complete] {
                remote.complete = complete == 1
            }
            if case .asset(let list) = fields[CommunitySchema.TrailManifest.cells] {
                let text = String(decoding: try await database.download(list), as: UTF8.self)
                remote.listed = Set(text.split(separator: "\n").map(String.init))
            }
        case .failed(let reason):
            throw CloudKitError(description: "reading the manifest failed — \(reason)")
        case .missing, nil:
            break
        }

        let candidates = remote.listed.sorted()
        let answers = try await database.lookup(candidates, desiredKeys: [CommunitySchema.TrailCell.digest])
        for (name, answer) in answers {
            switch answer {
            case .found(let fields):
                if case .text(let digest) = fields[CommunitySchema.TrailCell.digest] {
                    remote.digests[name] = digest
                } else {
                    // A record with no digest still exists.
                    remote.digests[name] = ""
                }
            case .failed(let reason):
                throw CloudKitError(description: "reading \(name) failed — \(reason)")
            case .missing:
                continue
            }
        }
        return remote
    }
}
