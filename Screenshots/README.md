# App Store screenshots

Everything needed to produce the App Store listing's screenshot set, and the
reasoning behind the parts that are not obvious.

## What App Store Connect actually requires

**One iPhone set, at 6.9".** Since App Store Connect's 2025 change an app
uploads a single 6.9" iPhone set — 1320 × 2868 — and every smaller iPhone size
is scaled from it. The iPhone Duo has a slot of its own; see *The iPhone Duo
set* below. OpenHikes builds for iPad too, and App Store Connect will not take
an iPad build without a 13-inch iPad set, 2064 × 2752 upright; see *The iPad
set*.

**Between one and ten of them, and these are ten.** The set is shot to be
uploaded whole, in the order of its numbers: App Store Connect orders
screenshots by the order they arrive, and the file names carry the listing's
order. Only the first three appear in a search result, so a set that is cut
short is cut from its end.

| # | Frame | What it has to say | Drawn on |
|---|---|---|---|
| 1 | `01-the-trail-in-3d` | The walk on a tilted map, the mountains risen under it, its photographs where they were taken | OpenHikes Terrain |
| 2 | `02-recording-a-hike` | It records, with the figures and the line two hours in | OpenHikes Terrain Dark |
| 3 | `03-nearby-trails` | Published hikes and waymarked OSM routes, listed and pinned | OpenHikes |
| 4 | `04-following-the-trail` | Where on the walk you are, and how much of it is left | OpenHikes Dark |
| 5 | `05-choose-your-map` | The four maps OpenHikes draws, by name, chosen over the map they change | OpenHikes |
| 6 | `06-draw-your-own-trail` | Plan a walk anywhere: four huts round the Tre Cime, and back to the first | OpenHikes Terrain |
| 7 | `07-download-a-country` | Any country's map, kept for a walk with no signal, chosen on the map it covers | OpenHikes |
| 8 | `08-the-hike-and-its-photos` | The hike's own screen: its profile, its figures and its photographs | a sheet |
| 9 | `09-the-weather` | The weather where the hiker is, now and for the week | a sheet |
| 10 | `10-share-a-hike` | The walk as a picture to send: its figures and line over one of its photographs | a photograph |

## Why these ten, in this order

**A frame is the app's own screen and nothing else.** No caption, no drawn
device, no two screens side by side: a frame is the PNG the simulator gave.
That is what App Review compares the app with, and it cannot go stale against
the app, because the next run shoots the app again. It also means nothing
outside the picture says what a frame is for. Each one has to say one thing
with what is on the screen, and the order has to do the rest.

**The first three are the listing, for most of the people who see it.** A
search result shows three frames, at the width of a thumb, beside three from
every other hiking app. So they answer the three things someone searching for
one wants to know:

- *What does the map look like?* Frame 01 is a map nobody else draws, tilted,
  with a walk and its photographs on it. It took the place of the same walk
  seen from straight above, which is the picture a hiking app's listing
  usually leads with.
- *Does it record my hike?* Frame 02 is the screen the app is opened for, two
  hours into a climb.
- *Where can I walk?* Frame 03 is the trails round the hiker.

They are a pale map, a dark one and a pale one, so the three are told apart
at that size, and the dark frame is the one an eye stops on among a page of
pale maps.

**No frame looks like the one before it.** The set this one replaced showed
the same walk down the same valley in five frames of ten, four of them from
straight above. Here each frame differs from its neighbour in the map it is
drawn on, in how much of it is map, or in both: a full map, then half a
sheet, a list, a chart, a row of cards, a route with numbered stops, a
country's outline, a full sheet, a blue sheet, a photograph.

**The four maps OpenHikes draws are each seen at full size, then named.**
OpenHikes Terrain is under the hero and the drawn trail, OpenHikes Terrain
Dark under the recording, OpenHikes under the nearby list, *Map Modes* and
the country, and OpenHikes Dark under the followed trail. Frame 05 then puts
the four in one row with their names, which is as many cards as the 6.9"
phone's row shows. `OpenHikesUITests/ScreenshotMap.swift` is the table, and
changing which frame shows which map is a change to it and to nothing else:
a frame chooses its map on *Map Modes* as a hiker does, asks for OpenHikes
Pro where the map needs it, and waits for its tiles by that map's colours.
The two dark maps are OpenHikes Pro; see *Before uploading*.

**A walk, then getting ready for one, then what is kept of it.** Frames 01
to 04 are the walk: its map, recording it, finding one, following it. Frames
05 to 07 are the evening before: the map chosen, a route planned, its country
downloaded. Frames 08 to 10 are what the app has for the hiker afterwards:
the hike's own screen, the weather for the next one, and a picture to send.

**One frame is somewhere else.** Every frame but the drawn trail is of the
Königssee, because the walk, its photographs and the nearby database are all
there (*The route*, *Photographs*). A listing read in Colorado or Kraków
takes that for where the app works, so frame 06 plans a walk in the
Dolomites, and frame 07 shows a continent. Bare maps of other ranges were
tried, the Matterhorn, Mont Blanc and Yosemite Valley on both Terrain maps,
and said little: a map with no walk on it is a map, and ice and bare rock
draw pale on the light map and grey on the dark one. What reads is a line
over wooded ground with water beside it, which is the Königssee.

**The weather is in, ninth.** It is the screen in the app that looks most
like another app, Apple's Weather, which it is drawn after on purpose, so it
is nobody's reason to download a hiking app. But a frame this far into the
gallery is read by someone checking what the app has, and *is there a
forecast* is one of the things they check. Its blue is also the one frame in
the set that is neither a map nor dark. If the set is cut to nine, this is
the frame to cut.

**What is not in the set, and why.**

- *The walk from straight above, with a photograph open.* The old hero. The
  tilted frame says everything it said, on a map that says more.
- *Totals.* A year of hiking as a chart is a good frame, and the fixture for
  it is not: `--ui-test-seed-hikes` makes *Seeded Trail 1* to *12*, a day
  apart. It needs a year of believable hikes written first.
- *A place's card, with its Wikipedia summary.* No test launch asks Wikidata,
  and the words are Wikipedia's, shown with a credit a frame would have to
  keep legible.

**The hiking routes are drawn in one frame, 05.** A hiker's map has every
waymarked route on it from the first launch, and no test launch reads the
layer's squares (*The trail squares* in `AGENTS.md`), so the frames had none.
Drawn on every frame they were tried and taken out again: each frame is a
picture of one walk, and a web of other lines round it is what the eye goes
to first. So `--ui-test-hiking-routes` gives them to *Map Modes* alone, where
the card that names them is selected and the map behind it shows what it
means. The rest are a map as *Clean Map* leaves it.

**Every frame imports the same walk in the same colour.** A hike imported from
a file is given a colour at random, and each frame imports its own — so the one
walk used to be orange in the hero, green on its own screen and pink in its
summary, and an orange or green draw sank the photo pins into the route's own
steepness colours. `--ui-test-route-hue=0.68` hands every frame the same indigo
from the same palette, a hue none of the steepness colours come near.

**Every frame draws its map from the tile server.** A test launch reaches no
tile server, so the default map falls back to openstreetmap.org's raster
tiles, which is not the map a hiker gets and is none of the other three.
`--ui-test-tile-server` gives the frames the vector
archives the server's manifest names, and the heights the two Terrain maps
are shaded from, so a run needs a connection to `tiles.openhikes.app`, and
shows whatever build it names.

**Every frame is shot in dark appearance, and only in that.** The map's
tiles do not turn over with the appearance, so over a light map a dark sheet
resting at its middle detent is grey glass. Over the two dark maps it is one
dark picture from edge to edge, which is why frames 02 and 04, the two whose
sheet covers half the screen with figures on it, are the ones drawn on them.

### What the frames are staged with

**01, the hero**, is the walk seen at an angle: OpenHikes Terrain lying over
the terrain, the Watzmann's flank and the lake's trench risen under the line
and its photographs, the map's own light and shadow on their slopes, and the
*2D* button that lays the map flat again standing over the location button.
OpenHikes Terrain is free, so nothing in the frame is bought. The frame
fits the walk with *Zoom*, lowers the sheet, and draws two fingers up the map
until it is tilted 35°, read back from the camera MapKit describes in the map
element's accessibility value. A map tilts about its middle, so the pins are
then drawn back to the middle of the open map, and the callout is opened on
the photograph farthest from the eye, where it covers the village the walk
sets out from rather than the climb the frame is of. Past the last ground it
has, MapKit draws flat grey, and whatever draws the map down the screen after
the tilt can bring that edge into the top of the picture: the room MapKit
makes for the callout did on the open Duo on its side. So the frame's last
move reads that grey's depth off the settled picture and draws the map back
up by it. It was shot on Thunderforest Outdoors, a Pro map with a key of its
own, while no map of ours drew its own relief.

**02, the recording**, is two hours into the walk rather than just started:
`--ui-test-seed-recording=KoenigsseeRinnkendlsteig` writes the journal of the
fixture's first 4.2 km — its own clock and heights, re-timed to end a moment
ago — and the recorder's own crash recovery resumes it
(`SeededRecordingFixture`). Every figure on the screen is the recorder's. It
used to walk twenty fixes 22 m apart at four seconds each, which read 18 km/h,
no climb, and a line along a village street. The frame closes the recovery's
own notice, which says, truthfully, that the recording was resumed. OpenHikes
Terrain Dark is chosen before the recording is opened, while the *Map Modes*
button is still on the map, and the capture gives the map two minutes to
draw: a map with relief works each tile's light and contours out on the
device, and under this frame it was still drawing twenty seconds after the
last zoom.

**03, the nearby list**, has a database of its own: `--ui-test-community=showcase`
(`SeededCommunityShowcase.swift`). The seeded scenarios the suites use draw
straight steps and squares a test can predict, which on a map of real paths
reads as exactly the test data it is. The showcase's two published walks follow
mapped paths around the landing — *Kührointalm and Back* is the opening five
kilometres of the hero's own fixture and back, *Malerwinkel Loop* is
OpenStreetMap relation 2428487 — under the seeded transport's invented hikers.
Its two waymarked routes are OpenStreetMap's own, relations 193469 and 222506,
under their own ids and tags, so their rows draw the red-white-red blaze and
the ends the signposts name. The lines are bundled as GPX in
`OpenHikes/SimulatedLocations/` (`KoenigsseeMalerwinkel`, `KoenigsseeGotzenalm`,
`HammerstielWatzmannhaus`), each with the ODbL notice, chained end to end from
the relation's ways and thinned in a scratchpad. The hiker is put in Schönau,
the map zoomed one step out around a pin, and the two walks' pins centred in
the band above the sheet once — a second, smaller pan is short enough for the
map to take as a tap, and a tap on a line opens that hike.

**04, following the trail**, is a location frame: the hiker stands on the line
5.9 km in, so the map draws them on it, the chart's tracker is where they are,
and the card reads *Live Progress* with the share walked and the distance left.
A single fix starts no walk, so the card is the follow's. On OpenHikes Dark
the line's steepness colours and the hiker's dot are the brightest things in
the picture.

**05, Map Modes**, is the sheet the map is chosen on, raised over the hero's
walk: the walk opened and fitted with *Zoom*, the map sheet lowered, and *Map
Modes* opened from the pill on the map. Its first four cards are the four
maps the set is drawn on. Its cards preview the ground the map is on, and
with no location granted that is `TilePreviewFrame`'s fallback, which is this
valley, so each card is a picture of the ground under it. The frame is shot
without `--ui-test-entitled`, so the two dark maps carry their locks and the
sheet says they need OpenHikes Pro, rather than the frame showing every map
as included. It is the one frame with the hiking routes on its map, under
their card. In one run of three with the layer on, the app stopped answering
for six minutes in this frame, and what it was doing then is not known; the
other two took a minute. The capture's retry is what answers that.

*Map Modes* grew a row for *Offline Maps*, and on a phone it came up over the
walk's last stretch to St. Bartholomä. So where the sheet covers the walk, the
frame measures how far up the sheet comes, closes it, and draws the walk into
the band above it with MapKit's one-finger zoom — a tap, then the same spot
held and drawn up — which zooms by any amount and, unlike a pinch, never turns
the map. Where the walk is drawn is read from the region MapKit reports for the
map and the fixture's own latitudes, since the line is no accessibility
element.

**06, the drawn trail**, is the round of the Tre Cime di Lavaredo, in the
Dolomites: *Rifugio Auronzo*, *Rifugio Lavaredo*, the *Dreizinnenhütte* and
the Langalm, picked from the maker's own search and closed with *Back to
Start*, routed in **Walking** mode on OpenHikes Terrain. The map is opened
there by `--ui-test-map-start`, so the search is answered near the peaks and
the launch needs no location: the walk is planned from home. Hiking mode
follows the trail graph, which no test launch is given; the frame's
`--ui-test-live-maker` lets that one launch ask Apple for directions and the
tile server for the heights its climb is measured from. The stops are named
as Apple names them, which for the third is the hut's whole title, cut short
by its row, and for the fourth the Langalm's Italian name. A stop Apple lists
as *Rifugio Locatelli* is an address at the foot of the road, not the hut.

**07, Offline Maps**, is the list of countries a hiker can keep, pushed into
the map sheet from the row at the foot of *Map Modes* and resting at its
middle detent, with Germany chosen on the map behind it. The list is the real
one: `--ui-test-offline-countries=showcase` reads
`OfflineCountriesShowcase.json`, a byte-for-byte copy of the tile server's
`countries/manifest.json` — every country and region, their outlines and what
each costs — rather than the ten coarse areas the suites predict. The hiker
stands in Schönau, as in frame 03, so the list opens nearest first with
Germany at its head. A tap on the map, a couple of kilometres of Bavaria,
chooses Germany, as a tap inside any outline chooses its country; a tap on the
row it chose then draws the map out to the whole country, outlined bolder and
tinted among its neighbours. The list goes to the row chosen on the map by
centring it, which leaves a line cut in half under the search field wherever
that falls, so the frame draws the list down — never up, which would raise the
sheet — until the edge falls in a gap. The launch has no download session, so
nothing downloads and the row offers *Download* with Germany's real size. When
the server's build moves, copy the manifest again
(`curl -sS https://tiles.openhikes.app/countries/manifest.json`) and give
`SeededOfflineCountryServerTests` the new count.

**08, the hike's screen**, is the sheet at its full height: the profile
coloured by its steepness, the figures, the name, what can be done with the
hike, and the photographs taken along it. The chart is tapped at the high
point before the shot, so its tracker points somewhere and the readout over
it names the alm's height and distance rather than the trailhead's.

**09, the weather**, is the sheet the badge on every map frame opens, as it
opens: now, the next hours and the week. The reading is `--ui-test-weather`'s,
since no test launch asks WeatherKit, with Apple's mark and its legal link at
the top as a shipping one has them. Its hours start from the hour the frame
is shot in, under a status bar pinned to 9:41, so shoot the set in the
morning if the two are to agree. An iPad's sheet is tall enough to reach the
fixture's daylight card, which has two hours of light left whenever it is
shot.

**10, the share card**, opens the summary of the walk that covered the whole
trail and *Share*, which puts the card on the first of the walk's
photographs, then taps the sixth in the strip under it — the viewing platform
with the lake below — and shoots the editor with no box selected: a first
card opens with its figures selected, so the frame taps them once to put
their options away. The card is a story's shape on every device, with the
bar above it and the strip of pictures beside it. This temporary hike is
renamed to *Königssee via Kühroint* through the normal title editor first,
which keeps the card's name on one line.

## Capturing

```sh
Scripts/screenshots.sh                                         # the 6.9" iPhone set
Scripts/screenshots.sh --device-type "iPad Pro 13-inch (M5)"   # the iPad's
Scripts/screenshots.sh --device-type "iPhone Duo"              # the open iPhone Duo's
Scripts/watch-screenshots.sh                                   # the watch's

Scripts/screenshots.sh --frame 03         # one frame, while debugging it
Scripts/screenshots.sh --clean            # delete every marked set first
```

One script shoots the phone's, the iPad's and the iPhone Duo's sets, one
`--device-type` a run, and takes the same options for each (*The iPad set*,
*The iPhone Duo set*). The watch's is a script of its own (*The Apple Watch
set*).

To use a simulator claimed from the pool, acquire a fresh owner for each batch
and pass its UDID with `--prepared-device`. This keeps the clean clone the
pool prepared instead of erasing it and downloading its system models again:

```sh
export OPENHIKES_SIM_POOL_PREFIX='OpenHikes Capture'
export OPENHIKES_SIM_POOL_DEVICE_TYPE='iPhone 18 Pro Max'
owner="screenshots-$$"
udid="$(Scripts/sim-pool.sh acquire --owner "$owner" --owner-pid "$$")"
trap 'Scripts/sim-pool.sh release --owner "$owner"' EXIT
Scripts/screenshots.sh --prepared-device "$udid" --pool-owner "$owner"
```

The caller releases that claim, including on failure. `--prepared-device`
expects an empty photo library; use a fresh pool owner for the next batch.
The device must belong to the configured pool, have an active claim for that
owner, and match `--device-type`. Templates and other sessions’ devices are
refused before preparation. The caller also shuts the device down by releasing
the claim. Only `iPhone 18 Pro Max`, `iPhone Duo` and `iPad Pro 13-inch (M5)`
are accepted; another type is rejected before a build instead of retrying
images with unsupported sizes.

Each device type has a simulator of its own (`OpenHikes Screenshots`,
`OpenHikes Screenshots iPad` and `OpenHikes Screenshots Duo`), so one type's
run never replaces the device another's is on. They share a derived-data
directory, `DerivedData/Screenshots`, and each run has its own logs there;
`--frame` narrows a failure to the one test. Run the sets one after the other:
two simulators driving MapKit at once slow the machine enough for the frames'
waits to start losing. The capture itself is `Scripts/lib/screenshots.sh`.

A run starts its simulator clean — a fresh clone of a settled template rather
than an erase, so its first boot downloads nothing (an erased iOS 27 simulator
fetches 1.4 GB of system models; see `Scripts/lib/simulator-templates.sh`), and
a device passed by UDID is the one exception, erased in place — pins the
status bar to 9:41 with a full battery
and full bars — *discharging*, since `charged` is a phone on a cable and draws
a green battery with a bolt through it — pins the locale, sets dark
appearance, grants location and photo access, adds the
stamped photographs, runs `ScreenshotUITests`, and writes the PNGs to
`Screenshots/Output/`. Only raw PNGs are exported, into a folder named for the
device, the locale and the date, such as `iphone_18_pro_max_en_ie_YYYY_MM_DD/`
or `iphone_duo_en_ie_YYYY_MM_DD/`. The date is UTC. Set
`OPENHIKES_SCREENSHOT_DATE=YYYY-MM-DD` to keep a longer batch of separate
device runs under one date.

Map captures wait for loaded tiles to stay unchanged for three seconds. The
animated location marker is excluded from that pixel comparison; moving its
center still restarts the wait.

Other sets and unrequested frames are preserved by default. `--frame 03`
replaces only frame 03 in the selected UTC date's set. To repair a set
on a later day, pin its original date, for example
`OPENHIKES_SCREENSHOT_DATE=2026-10-27 Scripts/screenshots.sh --frame 03`.
Without that date, the capture starts a set for today. Cleanup happens after the build and
installation succeed; a skipped set or a failed preparation keeps prior
captures. `--append` remains an alias for this default and cancels `--clean`.
Use `--clean` to remove prior sets marked by these scripts: every one in the
output root, another device's and the watch's too, so a batch of several
devices passes it to its first run alone. If requested frames
are skipped because the stamped library is missing, earlier sets are kept.
Unmarked folders,
summary images and other personal files are left alone, including with a
custom `--output`. Filesystem root, home, the checkout and its input directories
are refused as output roots. Older unmarked capture sets can be removed by hand.
The raw `xcodebuild` log and result bundle of
the last five completed runs stay under
`DerivedData/Screenshots/ScreenshotRuns/`, and the run
prints the path. Active runs are never pruned. A failing group still exports
frames from tests whose structured result is `Passed`; failed and crashed
tests contribute no images, and only missing frames are retried.

**Permissions are granted, never prompted for** — and location only for the
four frames that use it (02, 03, 04, 07), which run as a group of their
own after the grant. The alert used to come up over the first tap of each of
them; a frame is a picture of the app, not of its permission prompt. The grant
is not given to the other six, because MapKit draws the location dot on every map of
an authorised app, and the hero frame grew a stale dot beside its trailhead the
one time it was.

**Dark appearance loses the first tap on a segmented picker.** Frames 03 and 06
used to be blamed on the location alert; with the alert gone, both still took
two taps in dark, every run, where the light set that was shot then took one.
`tapUntilSelected` is the one place that answers it. Whether a hiker's finger meets the same thing is not
known yet — this machine has no `Simulator.app` to tap by hand.

Frames that did not come out are re-run once, and only those. That is not
politeness: the community frame waits on a seeded browse answering, and that
wait can lose to a busy machine rather than to a bug. Each frame also has a
five-minute allowance, so a stuck one is killed with a spindump rather than
holding the pass.

A nonzero `xcodebuild` exit rejects that group's captures even if it printed
a passing summary or attached images before its host crashed. Those frames
are retried together; raw logs and result bundles remain available to inspect.
Each invocation gives its logs and result bundles a timestamp and process ID,
so a targeted recapture preserves the evidence from the previous batch.

`simctl addmedia` is given the whole library in one call with a deadline. One
photograph at a time, straight after boot, it once hung on the fourth for
twenty-six minutes before any test had run; when the deadline passes the
device is started clean and prepared again, since the frames pick photographs by
their position in the library and a half-filled one cannot be added to.

The simulators are their own devices on purpose. A simulator that has been
used carries a tile cache, a photo library and possibly a simulated location
from an earlier run, and all three show up in a screenshot. It also means a
capture cannot collide with `Scripts/run-ui-tests.sh`, which claims its own
device for the same reason.

**The set is shot in English, with the locale pinned to `en_IE`.** One set
serves the listing in every language, so the scripts take no locale. The pin
is not an option either, because a simulator inherits the Mac's region,
and every figure in this app is formatted through the reader's locale on
purpose — so on a machine set to Hungary the whole set came out reading
"2,4 km", "2 000 m" and "2026. Sep 6.", all correct and none of it what an
English listing wants. `en_IE` is the one that is English, metric and writes a
date most of the world reads: `en_US` is imperial and `en_GB` prints road
distances in miles, which this app honours, so an `en_GB` frame reads "6.6 mi"
beside a German place name. The watch script pins the same one for the same
reason. The frames find what they tap by the app's English words.

`ScreenshotUITests` is deliberately **not** in `suites` in
`Scripts/run-ui-tests.sh`: it asserts almost nothing and exists to produce
files, so `--all` leaves it alone. The screenshot scripts name it explicitly,
and they are what set up the device the frames assume.

## The route

`OpenHikes/SimulatedLocations/KoenigsseeRinnkendlsteig.gpx` —
Königssee → Kühroint → Rinnkendlsteig → St. Bartholomä. 10.6 km, 584 m to
1426 m, 912 m of ascent, four and three-quarter hours with the stops in.

Three separate things went into that file, and only the third is invented:

- **The line** is OpenStreetMap relation 222517 (`AV Weg 443`), fetched whole
  and chained end to end, so it sits exactly on the trail the map draws. The
  file carries the ODbL notice in its `<metadata><copyright>`.
- **The heights** are from Stadia Maps' elevation service, which the app asked
  for a line's heights when the file was made, smoothed over a ±3-point
  window. Unsmoothed DEM samples put the ascent at 1123 m, which is 200 m of
  noise, and gave the speed model below spurious 40% gradients on 23 m
  segments.
- **The clock** is synthesised from a Tobler hiking function with three rest
  stops in it. That is what makes the overall and moving averages differ —
  2.23 against 2.75 km/h — which is the pair of figures the hike detail screen
  shows side by side and the reason it shows them.

Berchtesgaden rather than anywhere else because `CuratedTrailQuery`'s own
measurements were taken over this box. Re-measured while this was built: 94
`route=hiking` relations, 86 of them inside the 20 km span filter. The nearby
list has something in it here, which is not a safe assumption everywhere.

## Photographs

Frames 01, 08 and 10 import real photographs through the real library
and the real matcher, and skip without them. `--ui-test-seed-photos`, which the
functional suites use, generates gradients and scattered shapes — fine for a
layout, useless in a store listing.

Put JPEGs in `Screenshots/Photos/` and stamp them:

```sh
Scripts/stamp-hike-photos.swift \
    OpenHikes/SimulatedLocations/KoenigsseeRinnkendlsteig.gpx \
    Screenshots/Stamped \
    Screenshots/Photos/*.jpg

Scripts/screenshots.sh --photos Screenshots/Stamped
```

The stamper rewrites each photograph's EXIF time and GPS position to a point
spread along the track, which is what lets the app's own matcher
(`LibraryPhotoMatch`) find them and pin each one to the trail. Without it a
stock photograph is invisible to that scan: the feature works and has nothing
to work on. Originals are not modified.

Times are written in UTC with an explicit `OffsetTimeOriginal`, and the GPS
timestamp is written too, because a bare `DateTimeOriginal` is read in the
reader's own zone — which would put every photograph an hour or two off the
walk on a machine that is not in the Alps.

**Licensing is the part to get right.** These end up in a public store listing,
so they need to be photographs there is a right to publish: your own, or
CC0 / Unsplash / Pexels. Avoid CC-BY — a store screenshot has nowhere to put
the attribution it requires. Both `Screenshots/Photos/` and
`Screenshots/Stamped/` are gitignored; stock images do not belong in this
repository's history.

## Framing, and the one thing that kept breaking it

Four of the frames position the map themselves, because the app will not do
it for them: every camera move in `MapCoordinator+RouteFitting.swift` frames
into the strip above a sheet at its *middle* detent, which on this device is
about a quarter of the screen. Correct for the app; too small for a hero shot.

So the hero frame pans and zooms the map by hand before it tilts it,
measuring the photo pins between gestures and correcting. The measuring
matters — a zoom doubles whatever is left off-centre — and so does how the map
is let go of. A drag let go at speed leaves the map coasting, and MapKit
spends the first ten points of any drag telling it from a tap: the hero's pan
after its zoom landed 60% past its aim, and a third pan took most of that
back. Every pan in the set is `panMap(_:from:to:)` now, drawn slowly from ten
points behind its start and held before it lets go, and lands where it was
aimed. Frame 03 zooms out with a two-finger tap on one of
its pins, since the map's own centre is under the sheet, and pans once. Frame
02 measures the recording’s red stroke in the screenshot, zooming out and
centering until it fits above the measured sheet. The sheet is collapsed
temporarily to expose the map’s center for two-finger zoom-out taps, then
returned to its original height, with the detent checked before capturing.
This replaces the fixed upward pan that left the line running off the top of
the frame. Frame 05 draws the walk into the band *Map Modes* leaves.

Every frame with a map in it checks the rendered map for loading grids, then
compares map pixels across polls until its redraw settles, once, as it is
captured. A filled map alone is not ready: an enlarged lower-zoom tile can
still be waiting for its final detail. The nearby frame allows the least
loading grid.

**A dark map's loading grid is one colour.** Where a tile has not come, a map
view in dark appearance draws 43, 45, 47, and a light one 249, 245, 237. The
light map's check also counts any dark, neutral pixel as grid, which was
written for Apple's own dark map. On OpenHikes Dark that is the land itself,
its towns and its rock, so a frame on a dark map is held to the one colour
(`ScreenshotMap.isDark`). And a map with relief is slow to finish: OpenHikes
Terrain Dark was still drawing tiles twenty seconds after the recording's
last zoom, on a Debug build in a simulator, so a map is given two minutes to
come to rest.

**Zoom with a double tap, never `XCUIElement.pinch`.** A pinch rotates the map
a little, and that cost the most time here by far: a few degrees off north
turns a walk that is six kilometres north-to-south and under two wide into a
diagonal that fits no frame at any zoom. The frame used to pinch, tap MapKit's
compass to turn the map back, and pan twice more to recover — three gestures
undoing one. A double tap only zooms, and `zoomMapInOneStep(in:)` asserts the
compass never appears. The same rule runs through the set: choose the gesture
that does only what the frame needs, and wait on its effect, rather than make
a gesture known to disturb the screen and correct afterwards.

## Before uploading

- The iPhone frames are 1320 × 2868, and the iPad's 2064 × 2752. The scripts print each one's size; anything else is the wrong
  device.
- The OpenStreetMap attribution has to stay visible in every map frame. It is a
  licence condition, not decoration.
- Frames 02 and 04 are captured with `--ui-test-entitled`, because they are
  drawn on OpenHikes Terrain Dark and OpenHikes Dark, which OpenHikes Pro
  unlocks. Nothing else in the set is bought: the recording and the followed
  trail are free on any map, and frame 05 shows both dark maps with their
  locks. App Store guideline 2.3.2 asks the listing to say which featured
  items need a purchase, so the description's Pro paragraph has to name the
  two dark maps.
- Frames 01, 08 and 10 import the stamped photographs and skip without
  them; see *Photographs*.
- Shoot in the morning, between nine and ten if the weather frame's hours are
  to follow its 9:41 status bar: *Now, 10, 11* rather than *Now, 16, 17*.

## The iPhone Duo set

```sh
# Open the way it unfolds: the inner display in landscape, 2853 × 2007
Scripts/screenshots.sh --device-type "iPhone Duo"
```

App Store Connect takes an iPhone Duo frame of either display, either way up:
1398 × 2034 or 2034 × 1398 from the cover, 2007 × 2853 or 2853 × 2007 from the
inner one. One of those is shot: the inner display on its side, the way the
device opens. The inner display upright used to be shot too, and dropped, for
the reason the iPad's landscape set was (*The iPad set*): one device's frames
are one gallery, and two orientations in it looked wrong. The cover's set was
dropped after it, as a second gallery for one slot. The same ten frames are
shot as on the 6.9" phone, from the same test class, so a frame that breaks on
the Duo is a frame that breaks — the Duo is the same app in a window of
another shape, which is the point of shooting it. Its output directory,
`iphone_duo_en_ie_YYYY_MM_DD/`, keeps the set apart from the 6.9" one, whose
file names it shares.

The device type needs a runtime of its own (*The iPhone Duo* in `OPERATIONS.md`),
and its template, `OpenHikes Template (iPhone Duo, …)`, is built the first
time like any other: one download of the system's models, then clones.

**Opening it.** A simulator boots closed, and Xcode opens a Duo only by
hand, in Device Hub. The capture runs `Scripts/duo-pose.sh open` on the clean
device, which has hinge post the event Device Hub's hinge slider posts and
reads the display state back: open, with the inner display on its side, the
way it unfolds, or the run stops. hinge is an optional tool (*The iPhone Duo* in `OPERATIONS.md`), and on a
machine without it the set is skipped, with a message saying so, before a
simulator is touched. One unfold from cold is what that script can be relied
on for; see its header for the one that did not take, and what folding back
and forth did.

**Landscape is the side panel.** The inner display on its side is a window
wider than tall, so the map screen draws the sheet's contents as a panel
beside the map rather than a sheet over it, and the frames come out in that
shape: *Zoom* fits the route beside the panel, the sheet is never collapsed
and the route never expanded, and the nearby frame centres its pins in the map
the panel leaves open.

The hero's panel is drawn back to its top once the photographs are in, so
it reads from the profile down. The gallery is positioned inside the panel’s
scrolling viewport, and the share editor’s figures are moved beside its
route.

**Three things XCTest does differently on a Duo**, each answered in the test
class or the export rather than worked around in a frame:

- `XCUIScreen.main` is the cover display, open or closed — so an open frame
  shot from it is black. `capture(as:of:)` takes the screen whose size is the
  app window's.
- The inner display is captured a pixel short each way, 2006 × 2852, which App
  Store Connect refuses — and in landscape stored on its side, as the
  display's portrait pixels with an EXIF orientation. The export turns a frame
  upright in its pixels and puts the pixel back by repeating the edge row and
  column — `Scripts/lib/fit-screenshot.swift` — and leaves every frame that is
  neither as it was.
- `app.frame` keeps the inner display's portrait size after it has turned to
  landscape, and there `isHittable` answers no for everything in the side
  panel. The shared helpers measure the window instead, and take a centre in
  it as reachable where the hit test is wrong — see
  `OpenHikesUITests/WindowSupport.swift`.

Two-finger element gestures can resolve against the Duo's inactive display,
the folded-away cover. The recording’s zoom and the gallery/card drags use
`ScreenshotDisplayGesture`, which sends touch paths to the screenshot’s
explicit display ID and converts points using its image orientation. These
private XCTest selectors are checked before use and live only in the UI
test target. After zooming, the recording waits for colored map terrain to
replace the placeholder grid before capture.

## The iPad set

```sh
# Upright, 2064 × 2752
Scripts/screenshots.sh --device-type "iPad Pro 13-inch (M5)"
```

App Store Connect takes a 13-inch iPad frame at 2064 × 2752, which is what an
iPad Pro 13-inch (M5) simulator captures upright, and scales every smaller
iPad's from it. The same ten frames are shot from the same test class, into
`ipad_pro_13_inch_m5_en_ie_YYYY_MM_DD/`.

**Upright only.** App Store Connect takes 2752 × 2064 too, and the set used to
be shot both ways up. But the App Store draws a device's frames as one gallery,
and the landscape ones looked wrong in it beside the portrait ones, so only
the open iPhone Duo is shot on its side.

**Upright is the side panel**, since an iPad is wide enough for a map beside
it (*The map screen* in `AGENTS.md`). The frames come out in the shape the
open Duo's landscape set has, with one difference: upright, the panel is
tall enough to show the chart and the gallery at once, so frame 08 is left as
it stands rather than scrolled until the gallery meets the panel's bottom
edge, which nothing could bring it to.

`isHittable` answers no for everything in the panel on an iPad, as on the
open Duo on its side, so the shared helpers take a centre in the window as
reachable there (`OpenHikesUITests/WindowSupport.swift`).

## The Apple Watch set

```sh
Scripts/watch-screenshots.sh
```

That creates a dedicated `Apple Watch Ultra 4 (49mm)` simulator and a companion
iPhone, erases the watch, pairs the two, pins the locale, builds, installs, and
writes five PNGs at 422 × 514 under
`Screenshots/Output/apple_watch_ultra_4_49mm_en_ie_YYYY_MM_DD/`. The duration
depends on pairing and map-tile availability. The watch preserves the phone
sets already captured. `--clean` removes
previously marked capture sets only after build, install and map warm-up succeed.

| # | Frame | What it has to say |
|---|-------|--------------------|
| 1 | `01-your-trails` | Your hikes, on your wrist |
| 2 | `02-the-trail-on-your-wrist` | The route on a real map — the reason to raise it |
| 3 | `03-how-much-is-left` | How far, how much is left, still on the trail |
| 4 | `04-recording-from-the-wrist` | It records on its own, with a heart rate |
| 5 | `05-your-iphone-s-hike` | Your iPhone's recording, driven from here |

### It is launched, not tapped

There is no watch equivalent of `ScreenshotUITests` and there is not going to
be one: `OpenHikesWatch` has no test bundle and no gate boots a watch
simulator, and `simctl` can install, launch and photograph a watch app but
cannot tap one.

So a frame is a *launch*. `Scripts/watch-screenshots.sh` launches the app once
per frame with that frame's `--ui-test-*` arguments, `WatchLaunchEnvironment`
parses them, and `SeededWatchFixture` puts the watch in the state they
describe. The payloads it builds are the real ones — a `WatchLibraryDigest`, a
`WatchTrailPackage`, a `WatchPhoneRecording` — because a watch simulator has no
paired phone and every screen in this app is drawn from something that arrives
over `WCSession`. The position on the trail is matched by the real
`WatchRouteTracker` rather than invented, so the figures on frame 3 are the
ones that trail and that place genuinely produce.

The route is the same Königssee walk the iPhone set uses, decimated to 128
points in `SeededWatchRoute.swift`.

This also replaces what looking at a watch screen used to cost: editing
`OpenHikesWatchApp`'s `WindowGroup` to point at the screen and putting it back
afterwards.

### Three things that are not like the iPhone set

- **The status bar cannot be pinned to 9:41.** `simctl status_bar override`
  answers "Status bar overrides not supported on this platform" on every
  watchOS device. The time in the frames is the time they were taken.
- **The appearance is not set.** `simctl ui … appearance` answers "Runtime
  does not support userInterfaceStyle", because watchOS has no light mode: the
  system draws dark and the app draws on it.
- **The locale is pinned, to `en_IE`.** A simulator inherits the Mac's region,
  which here produced "4,2 km" and "2026. Sep 7.". `en_IE` is the English
  locale that is also metric — `en_US` is imperial and `en_GB` prints miles,
  which this app honours.

### When the map comes out grey

A green route on a flat grey grid is MapKit's placeholder, which is also what
this app genuinely looks like offline — so the frame is wrong in a way that
reads as deliberate. There are two causes and both are handled:

- **A paired watch fetches its tiles through its companion.** The watch's log
  says `[GeoServices:TileLoading] [Companion] … com.apple.nanomaps.xpc.
  GeoServices was invalidated`, with each request timing out after exactly
  60 seconds. The script launches `com.apple.Maps` on the companion to start
  that stack: once the watch is up, and from a stop, because a Maps that was
  running before the erased watch came back gives it no tile (`Paired device
  finished request without sending information for tile`, two minutes after
  each request). Even then the first warm-up can come out as the grid, so a
  map that does not draw has Maps restarted and is warmed again, up to three
  times. This is the one to suspect first if the frames regress.
- **A cold cache is slow.** The device is erased every run, so the tiles are
  always fetched fresh. The map frame polls its rendered pixels, up to 120
  seconds (`OPENHIKES_WATCH_MAP_SETTLE`), and fails if the loading grid remains.
  The checker is compiled once per run. Loaded pixels, camera and status bar
  must remain unchanged for the `--settle` interval before export.
  The last readiness image stays in `DerivedData/WatchScreenshots/` for diagnosis.
  The default `--settle` interval is 15 seconds and does not move the map deadline.

`--no-pair` is the fallback: an unpaired watch uses its own network and always
draws its map, at the cost of a red crossed-out iPhone in every status bar.
`--no-erase` keeps the tile cache between runs.

### Pairing is done once

The pair survives both the erase and the simulators being shut down, so the
script only pairs when the pairing is not already right. That is not an
optimisation: re-pairing forces a sync, and a watch in the middle of one
reports no companion and starves MapKit for a minute or more — which looks
exactly like a bug in the app. A run that does have to pair waits the sync out
before capturing anything.

The companion also carries the **phone** app, which is why the paired path
builds the `OpenHikes` scheme rather than `OpenHikesWatch` (the iOS app embeds
the watch one, so it is still one build). watchOS mirrors the companion's app
list, and a watch app whose phone app is missing is an orphan that the pairing
sync deletes — some minutes in, which is the middle of a capture. The symptom
is `simctl launch` refusing with `FBSOpenApplicationServiceErrorDomain` code 4
for an app that was launching a minute earlier, and it survives a reboot,
because the app is genuinely gone.

## The home page

The site's home page, `docs/index.html`, shows five iPhone frames and watch
frames 03 and 04, as WebP copies in `docs/images/`. The five are from a set
shot before this one, in light appearance, and the page's files keep the
names that set gave them:

| On the page | This set's frame |
|---|---|
| `04-following-the-trail.webp` | `04-following-the-trail` |
| `05-recording-a-hike.webp` | `02-recording-a-hike` |
| `08-draw-your-own-trail.webp` | `06-draw-your-own-trail` |
| `03-nearby-trails.webp` | `03-nearby-trails` |
| `07-choose-your-map.webp` | `05-choose-your-map` |

Remake all five together, never one beside the others: a dark frame beside a
light one is two sets. Remade from this set, the recording and the followed
trail are on the two dark maps, which are OpenHikes Pro, and the drawn trail
is in the Dolomites, so read the page's words beside its pictures again and
change each frame's `alt` text to what it now shows. Frames 01, 08 and 10 are
not among the five: they carry the stock photographs, which stay out of this
repository's history (*Photographs*). The *Map Modes* frame shows the other
maps' previews beside OpenStreetMap's, credited in its own bottom row, so the
page's footer says they are credited there.

After a reshoot, remake the copies from the new sets with `cwebp`, from
Homebrew's `webp`, under the names the page asks for:

```sh
phone=Screenshots/Output/iphone_18_pro_max_en_ie_YYYY_MM_DD
while read -r frame page; do
  cwebp -q 82 -m 6 -sharp_yuv -resize 600 0 "$phone/$frame.png" -o "docs/images/$page.webp"
done <<'FRAMES'
04-following-the-trail 04-following-the-trail
02-recording-a-hike 05-recording-a-hike
06-draw-your-own-trail 08-draw-your-own-trail
03-nearby-trails 03-nearby-trails
05-choose-your-map 07-choose-your-map
FRAMES
watch=Screenshots/Output/apple_watch_ultra_4_49mm_en_ie_YYYY_MM_DD
for frame in 03-how-much-is-left 04-recording-from-the-wrist; do
  cwebp -q 85 -m 6 -sharp_yuv "$watch/$frame.png" -o "docs/images/watch-$frame.webp"
done
```

Each frame's `alt` text on the page says what it shows without quoting its
figures, so a reshoot changes it only when a frame shows something else.
