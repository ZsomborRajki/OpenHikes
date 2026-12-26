# OPERATIONS.md

This file covers releases, CloudKit schema changes and deployment state,
the iPhone Duo simulator and running the Mac build outside Xcode.

Maintainers refresh the tile server from the private
[OpenHikesTiles runbook](https://github.com/ZsomborRajki/OpenHikesTiles/blob/main/OPERATIONS.md).
The Swift build tools and the manifest the app bundles stay here.

None of this is needed to change the app's code, so it stays out of
[`AGENTS.md`](AGENTS.md), which every agent session loads whole. `AGENTS.md`
keeps the rules a change must not break and points here for the steps. Cite
this file by section name, as `AGENTS.md` is cited.

## Releasing

- **Upload with the TestFlight workflow.** `.github/workflows/testflight.yml`
  runs on demand with the version to ship (`gh workflow run testflight.yml -f
  version=<version> -f cloudkit_promoted=true`). It archives the branch it is
  run from, uploads it and pushes its tag. Its header lists the `testflight`
  environment's secrets and how to set them.
  - It stamps the version at build time and commits nothing, because `main`
    takes no pushes. So the tags, not `project.pbxproj`, record what shipped.
  - Each version's builds start at 1. After that, the build number is one
    past the highest build tagged for that version
    (`Scripts/release-version.sh`).
- **Promote the CloudKit schema before uploading.** An App Store Connect
  upload, TestFlight included, is signed for the production container, and a
  save there cannot add a field. Check production against the model first
  (*CloudKit deployment state*, then *Promoting a CloudKit field*). Nothing
  can check it for the workflow, so it refuses to start until
  `cloudkit_promoted` is ticked.
- **Every archived commit carries a tag**,
  `v<MARKETING_VERSION>-<CURRENT_PROJECT_VERSION>`, which the workflow pushes.
  There are no release branches, so a tag is the only way to map an Organizer
  crash report to a revision. Add a GitHub Release for App Store builds.

## CloudKit

The rules a synced field is held to are *CloudKit* in `AGENTS.md`.

### Promoting a CloudKit field

A new synced field must be promoted before any build that writes it reaches
the production environment, and an App Store Connect upload, TestFlight
included, does:

1. `xcrun cktool export-schema`, then add the line.
2. `validate-schema`, then `import-schema --environment development`.
3. Re-export and check the result.
4. Promote in the Console. `cktool` has no promote command.

Field shapes:

| Swift type | CloudKit field |
|---|---|
| `String?` | `STRING QUERYABLE SEARCHABLE SORTABLE` |
| `Data?` or a `Codable` array, without external storage | `BYTES QUERYABLE SORTABLE` |
| `Int` or `Bool` | `INT64 QUERYABLE SORTABLE` |
| `Double` or `Double?` | `DOUBLE QUERYABLE SORTABLE` |

A hand-declared shape is inferred, so let a development build save the field
once before promoting. An `@Attribute(.externalStorage)` column, such as
`Hike.route`, also mirrors through a `CD_<name>_ckAsset` asset field: check
that the development export has it, and promote both.

The public database's types change the same way, by import, and their index
list is read again after every change (*A new field arrives indexed* in
`AGENTS.md`).

### The links' record type

*Links to a hike* (`AGENTS.md`) needs two record types in both environments
before a build that writes them reaches production:

- `CD_HikeShareLink`, the mirrored rows that name a hike's links
  (`MirroredCloudKitSchema.recordTypes`): `CD_createdAt TIMESTAMP`,
  `CD_digest`, `CD_hikeID` and `CD_linkID` as `STRING QUERYABLE SEARCHABLE
  SORTABLE`, `CD_isConfirmed INT64`, and SwiftData's `CD_entityName`, with
  the grants of `CD_TrailPoint`. No relationship column: the rows join on
  `CD_hikeID`.
- The `HikeLink` type, in development before a debug build first shares,
  because a first save would create it with every index. It is added to
  the export as it is below. Its fields carry
  no `QUERYABLE`, `SEARCHABLE` or `SORTABLE`, the system ones included: no
  index is the point.

```
RECORD TYPE HikeLink (
    "___createTime" TIMESTAMP,
    "___createdBy"  REFERENCE,
    "___etag"       STRING,
    "___modTime"    TIMESTAMP,
    "___modifiedBy" REFERENCE,
    "___recordID"   REFERENCE,
    document        STRING,
    GRANT WRITE TO "_creator",
    GRANT CREATE TO "_icloud",
    GRANT READ TO "_world",
    GRANT WRITE TO reviewer
);
```

Re-export after the import and read the type back: no index on any field, and
those four grants. The Worker in the OpenHikes Web repository reads it with a
CloudKit API token for the same environment, kept as the Worker's secret.

### CloudKit deployment state

Checked 2026-12-02. Development and production both export
`md5 85c02434532b8c76e572d91624c8ec33`. Both have *The links' record type*:
the `HikeLink` type, with no index and its four grants, and
`CD_HikeShareLink`, declared by hand, each imported into development by
`cktool` and promoted that day. `CD_HikeShareLink`'s shape is inferred and
not yet seen coming out of a build's save. Both also carry `CD_shareLinks`
on `CD_Hike`, promoted the same day for an earlier shape of the links,
which nothing writes and a production field cannot be deleted. Both carry
`CD_symbol` on `CD_Hike` as well: builds through 1.7.5 write it, the same
symbol name on every hike, and nothing later reads or writes it.
Both have the two trail-square record
types, `CuratedTrailCell` and `CuratedTrailManifest`, neither with an index.
Both hold the same build of all four sets of squares, from OpenStreetMap as of
2026-11-17 23:00 UTC, each marked as the whole world under its own manifest
(checked 2026-11-18): `trails1_manifest`, `routes1_manifest`,
`places1_manifest` and `graph1_manifest`. Builds v1.5-1 to v1.7-1 read them,
and nothing later does (*The public database's copies of the squares*). Both
have a column for every attribute in `MirroredCloudKitSchema.recordTypes`.
Besides `CD_shareLinks` and `CD_symbol`, the only live columns the contract
does not name are SwiftData's own `CD_entityName`, the to-one reference
columns that the contract lists as relationships, and the
`CD_route_ckAsset`, `CD_rawRoute_ckAsset` and `CD_originalRoute_ckAsset`
asset fields of the three external-storage attributes. Re-export before believing these numbers, and update this
paragraph when they move. Deployment facts live here, not in code.

### The public database's copies of the squares

Builds v1.5-1 to v1.7-1 read the squares as `CuratedTrailCell` records, under
the same names (*Persisted identifiers* in `AGENTS.md`), and nothing later
does. Leave these copies in place without refreshing them. Once those builds
are gone, `Scripts/trail-cells.sh prune` takes a set down. It marks the set's
manifest incomplete first so those builds fall back to Overpass, deletes the
squares, and deletes the manifest record last because it is the only list
of them. Both record types were added
by schema import before the first upload, for the reason *A new field arrives
indexed* in `AGENTS.md` gives.

## Simulators and the Mac

### The iPhone Duo

- **It needs a runtime of its own, which runs no other device:** iOS 27.1 as
  Xcode 27.1 installed it, and a build of iOS 27.2 for the Duo alone under
  Xcode 27.2. No gate runs on a Duo: CI's tests compile the 27.1 SDK's Duo
  APIs and run on an `iPhone 18 Pro` (*CI* in `AGENTS.md` has the gate, and
  the Xcode a release is built with). Templates
  and the pool pick the newest runtime that runs their device type, never
  just the newest.
- **It boots closed**, on the cover display (466 × 678 points).
  `Scripts/duo-pose.sh open --device <udid>` unfolds it to the inner display
  (669 × 951, upright) and reads the display state back.
  `--orientation landscape` leaves it 951 × 669, wide enough for the map
  screen's side panel.
- **Opening it takes hinge**
  ([artemnovichkov/hinge](https://github.com/artemnovichkov/hinge)), an
  optional Homebrew tool. Give it the pool device every time (`-d "$udid"`):
  without `-d` it folds the only booted iPhone Duo, which on a shared machine
  can be another session's.
- **XCTest sees it through the cover.** `XCUIScreen.main` is the cover display
  open or closed, and on the inner display turned sideways `app.frame` stays
  portrait while `app.windows.firstMatch.frame` turns. There `isHittable` also
  answers no for everything in the side panel, so the shared helpers measure
  the window and skip it (`OpenHikesUITests/WindowSupport.swift`).

### Running the Mac build outside Xcode

Build with `-destination 'platform=macOS,arch=arm64,variant=Designed for
iPad'`, put the `Debug-iphoneos` app inside a wrapper
(`X.app/Wrapper/OpenHikes.app`, with an `X.app/WrappedBundle` symlink to it)
and `open` the wrapper. What a Mac build must keep is *The Mac* in
`AGENTS.md`.
