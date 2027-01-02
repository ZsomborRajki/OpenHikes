# Security Policy

## Supported versions

OpenHikes is a single-developer project with no release branches. Only the
current `main` is supported; fixes land there and nowhere else.

## Reporting a vulnerability

**Please do not open a public issue for a security problem.**

Use GitHub's [private vulnerability
reporting](https://github.com/ZsomborRajki/OpenHikes/security/advisories/new)
for the repository, or email <zsombor.rajki@gmail.com> if that is unavailable.

Please include what you found, how to reproduce it, and what an attacker gets
out of it. You should get an acknowledgement within a week. There is no bounty
programme.

## What is in scope

The app is local-first and there is no OpenHikes account, but that is not the
same as having nothing on a server. Sharing a hike publishes it to a **public
CloudKit database this project owns and every user can read**, and its security
is entirely a hand-maintained configuration of permissions and indexes. That is
the most interesting thing here to report on, so it is named first.

### The public community database

What each record type grants, and which indexes it has, is the table in *The
schema is the moderation gate* in [`AGENTS.md`](AGENTS.md). Anything the
deployed environment does that contradicts that table is worth reporting.
These are the findings that matter most:

- **An upload that anybody but the reviewer can change.** That is a write to a
  `CommunityHikeSubmission` or a `CommunityPhotoSubmission` by an account
  outside the `reviewer` role, its own author above all: `_creator` may read
  one and no more. An approved upload could then be swapped and served
  unreviewed.
- **Any way to list uploads.** Neither of those types has an index,
  `___recordID` included, and any index on one is a finding, because nothing
  else keeps world-readable pending uploads from being listed. It has gone
  wrong once: a field reached the development environment with every index,
  because a first save had created it there.
- **A publication by anybody but the reviewer:** a `CommunityHike` or a
  `CommunityPhotoContribution` created or written by an account outside the
  role. That the app has a method for it
  (`CommunityPublishing.publish(_:reviewed:)`) is not a finding, because the grant is
  the control. That such a call **succeeded** is.
- **A read of the reviewer's queue.** `CommunitySubmissionNotice` is indexed
  on purpose, and only the role may read or write one. Any read by another
  account is a finding, because a notice names a pending upload and a name is
  all it takes to fetch one.
- **A way to list one person's hikes or photographs**, such as an index on
  `authorID`, on either published type. Their other indexes are meant.
- **A write to `CuratedTrailCell` or `CuratedTrailManifest`** by an account
  outside the role, or to the bucket behind `tiles.openhikes.app`, which only
  the maintainer writes. What they hold is drawn on hikers' maps as a trail to
  walk or a place to stop. A read is not a finding: it is all open data.
- **A way to list or guess `HikeLink` names, an index on that type, or a write
  to one by anybody but its creator and the role.** Nobody reviews a shared
  link, and its record name, 22 random characters, is all that keeps it to the
  people its author sent it to.

**Known and accepted, so a report of it is not new:** an unreviewed submission
is readable by anyone holding its record name — unguessable, and not
enumerable, but a name rather than a permission. What would be new is a way to
*obtain* such a name without being given it.

### On the device

- Data reaching somewhere it should not — the mirrored (private) CloudKit
  database, the `group.tappium.com.OpenHikes` App Group store the widget reads,
  the photo library, a tile provider's servers, or the paired Apple Watch.
  Nothing should reach the watch but what iOS itself shows there, such as the
  Live Activity and notifications, and what the app sends it through
  `WatchLink`:
  - the name, date, distance and duration of the hiker's newest hikes and of
    those sent to the watch, and the *Auto-Pause* and junction warning switches
  - the trail the hiker opens on the watch, and each one sent there from a
    hike's screen: its name and colour, its line with heights and pauses, its
    length and climb, and, with junction warnings on, its junctions
  - while the watch app is reachable, what the phone's recorder is doing: its
    state, time and distance, and the name of the trail it is on
  - the answer to a button pressed on the watch, and a receipt for each walk
    the watch recorded
- Anything exploitable through untrusted input: an imported GPX file, an
  `openhikes://` deep link, a response from a tile or Overpass endpoint, a
  payload crossing the watch link (`WatchLink` is the only decoder on either
  side), the contents of a community record — which is text and assets
  another user uploaded — or a square of OpenStreetMap's data or of
  Copernicus' heights, from the tile server or a downloaded area
  (`TrailCellFile`, `RouteSquareFile`, `PlaceSquareFile`,
  `TrailGraphSquareFile` and `ElevationSquareFile` are their only decoders).
- A committed credential, even if the commit is old. The app needs no key of
  its own; the private half of the server-to-server key
  `Scripts/trail-cells.sh` uploads with is kept outside the repository.

## What is not in scope

- Anything requiring physical access to an unlocked, already-trusted device.
- Map data and tiles served by OpenStreetMap or Apple — those are the
  providers' to secure. Report abuse to them.
- Vulnerabilities in Apple's frameworks. Report those to
  [Apple](https://security.apple.com/).

## What is already on

Secret scanning and push protection are enabled on this repository, so a
recognised credential is blocked at push time rather than found afterwards.
Dependency updates come from [Dependabot](.github/dependabot.yml), and
[CodeQL](.github/workflows/codeql.yml) analyses Swift on every pull request that
touches it, on every push to `main`, and weekly.
