# App Store screenshots

How to shoot the App Store listing's screenshot sets, what each frame is
staged with, and how to remake the copies the About page shows.

## Capturing

```sh
Scripts/screenshots.sh                                         # the 6.9" iPhone set
Scripts/screenshots.sh --device-type "iPad Pro 13-inch (M5)"   # the iPad's
Scripts/screenshots.sh --device-type "iPhone Duo"              # the open iPhone Duo's
Scripts/watch-screenshots.sh                                   # the watch's

Scripts/screenshots.sh --frame 03         # one frame, into today's set
Scripts/screenshots.sh --clean            # delete every marked set first

# One frame again, into the set of an earlier day
OPENHIKES_SCREENSHOT_DATE=2026-10-27 Scripts/screenshots.sh --frame 03
```

`--help` lists every option of either script. Before the first run:

- Frames 01, 08 and 10 need a stamped photo library in `Screenshots/Stamped/`,
  and are skipped without one (*Photographs*).
- Every map is drawn from `tiles.openhikes.app`, and frame 06 asks Apple Maps
  for places and directions, so a run needs a connection, and one that is not
  in Low Data Mode: the app fetches no tiles over that.
- The Duo's set needs hinge (*The iPhone Duo set*).

**Run the sets one after the other.** Two simulators driving MapKit at once
slow the machine enough for the frames' waits to run out.

**Output.** Raw PNGs go to `Screenshots/Output/`, which is gitignored, in a
folder named for the device, the locale and the UTC date, such as
`iphone_18_pro_max_en_ie_YYYY_MM_DD/`. `OPENHIKES_SCREENSHOT_DATE=YYYY-MM-DD`
names another date: set it to keep a batch of devices that runs past midnight
together, or to repair a set on a later day.

- `--frame` replaces only the frames it names, in that date's set. Everything
  else in the output folder is kept.
- `--clean` deletes every set these scripts have marked as theirs, another
  device's and the watch's too, so in a batch pass it to the first run alone.
  It waits until the app is built and installed, and keeps the earlier sets
  where a requested frame is skipped for want of photographs. A folder the
  scripts did not make is never touched.

**Frames that do not come out are shot once more**, and only those. If one
fails again, its log and result bundle are under
`DerivedData/Screenshots/ScreenshotRuns/`, in the folder the run prints. The
frames are the tests of `ScreenshotUITests`, which only these scripts run:
they set up the device the frames assume.

**The simulator** is the script's own, one for each device type, and starts
clean, because a tile cache, a photo library or a location left by an earlier
run shows in a frame. To shoot on a pool device instead, take it with a fresh
owner for each batch, since `--prepared-device` expects an empty photo library:

```sh
export OPENHIKES_SIM_POOL_PREFIX='OpenHikes Capture'
export OPENHIKES_SIM_POOL_DEVICE_TYPE='iPhone 18 Pro Max'
owner="screenshots-$$"
udid="$(Scripts/sim-pool.sh acquire --owner "$owner" --owner-pid "$$")"
trap 'Scripts/sim-pool.sh release --owner "$owner"' EXIT
Scripts/screenshots.sh --prepared-device "$udid" --pool-owner "$owner"
```

Pass `--device-type` as well when the pool's type is not the 6.9" iPhone. The
caller releases the device, which also shuts it down.

**One set, in English and in dark appearance, serves the listing in every
language.** The scripts pin the locale to `en_IE`, the English one that is
metric throughout, and the phone script pins the status bar to 9:41.

## Before uploading

These are the sizes App Store Connect takes. It scales every smaller iPhone's
and iPad's frames from the first two.

| Set | Size | From |
|---|---|---|
| 6.9" iPhone | 1320 × 2868 | iPhone 18 Pro Max |
| 13-inch iPad | 2064 × 2752 | iPad Pro 13-inch (M5), upright |
| iPhone Duo | 2853 × 2007 | iPhone Duo, open, on its side |
| Apple Watch | 422 × 514 | Apple Watch Ultra 4 (49mm) |

- Upload a set whole and in the order of its numbers: App Store Connect takes
  up to ten, and orders them as they arrive.
- The credits have to stay visible in every map frame. They are a licence
  condition, not decoration.
- Shoot between nine and ten in the morning if the weather frame's hours are
  to follow its 9:41 status bar: *Now, 10, 11* rather than *Now, 16, 17*.

## The frames

The iPhone, the iPad and the iPhone Duo are shot from the same ten tests.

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

- **A frame is the app's own screen and nothing else**: no caption and no drawn
  device.
- **The order:** a search result shows only the first three, so they answer
  what the map looks like, whether the app records, and where to walk. After
  them come following a walk, getting ready for one, and what is kept of it.
  To cut the set to nine, drop the weather.
- **The maps:** the four that OpenHikes draws are each seen at full size, and
  no two neighbours among the first seven share one.
  `OpenHikesUITests/ScreenshotMap.swift` says which frame is on which, and a
  change goes there and nowhere else.
- **Dark appearance only:** frames 02 and 04, half covered by a sheet, are on
  the two dark maps, so that each is one dark picture from edge to edge.

### What each is staged with

Every frame launches with `--ui-test-expanded-sheet`, which rests the sheet at
its middle, and `--ui-test-tile-server`, without which a test launch asks the
tile server for nothing and never shows the maps a hiker gets. Every frame but
03, 06 and 07 also has the walk of *The route*, always in the same indigo:
`--ui-test-import-gpx=KoenigsseeRinnkendlsteig` (02 seeds a recording of it
instead) and `--ui-test-route-hue=0.68`. A hue is otherwise picked at random,
and an orange or a green line sinks into its own steepness colours.

The script grants location to 02, 03, 04 and 07 alone
(`screenshot_location_frames`), because once it is granted MapKit draws the
location dot on every map.

What follows is what each frame adds, and what has to be true when it is shot.
How it gets there, gesture by gesture, is in `ScreenshotUITests` and its
extensions, beside each gesture.

**01, the hero.** `--ui-test-weather`, and four of the stamped photographs.
The whole walk is fitted and the sheet lowered, the map is tilted about 35° so
that *2D* is offered, the callout of the farthest photograph is open, and none
of the flat grey MapKit draws past a tilted map's last ground shows at the
top.

**02, the recording.** `--ui-test-enable-location`, `--ui-test-weather` and
`--ui-test-seed-recording=KoenigsseeRinnkendlsteig`, which leaves the journal
of the walk's first 4.2 km for the recorder to recover
(`SeededRecordingFixture`), so every figure is the recorder's own. The hiker
stands a few metres on from its last point. The recovery's notice is closed,
and the red line fits above the sheet.

**03, the nearby list.** `--ui-test-enable-location` with the hiker in
Schönau, and `--ui-test-community=showcase` (`SeededCommunityShowcase.swift`):
two published walks and two waymarked OpenStreetMap routes, under their own
relation ids. Their lines are GPX files in `OpenHikes/SimulatedLocations/`,
each with the ODbL notice. At least two pins stand clear of the sheet.

**04, following the trail.** `--ui-test-enable-location` with the hiker on the
line, 5.9 km in, and `--ui-test-weather`. The card under the chart reads *Live
Progress*.

**05, *Map Modes*.** `--ui-test-hiking-routes`, on this frame alone: here the
layer is named on a card, and on any other it is a web of lines round the walk
the frame is of. The walk is in sight above the sheet, OpenHikes is the
selected card, and every card has drawn its preview.

**06, the drawn trail.** `--ui-test-map-start=46.6187,12.3023`, which opens the
map on the Tre Cime with no location, and `--ui-test-live-maker`, which lets
this launch ask Apple Maps for directions and the tile server for heights. The
stops are found by Apple's own names for them
(`ScreenshotUITests+TrailMaker.swift`), so a name Apple changes fails the
frame. The mode is *Walking*, because no test launch is given the trail graph
that *Hiking* follows. Every leg is routed and the climb measured.

**07, *Offline Maps*.** `--ui-test-enable-location` with the hiker in Schönau,
and `--ui-test-offline-countries=showcase`, which reads
`OfflineCountriesShowcase.json`, a copy of the tile server's
`countries/manifest.json`. The list is nearest first, Germany is chosen on the
map and in the list, and no line of the list is cut in half at its top. Nothing
downloads. To bring the sizes up to date, copy the manifest again and give
`SeededOfflineCountryServerTests` the new count:

```sh
curl -sS https://tiles.openhikes.app/countries/manifest.json \
  -o OpenHikes/SimulatedLocations/OfflineCountriesShowcase.json
```

**08, the hike's screen.** `--ui-test-weather`, and all the stamped
photographs. The sheet is at its full height, the chart's tracker is on the
high point, and the photographs are in view.

**09, the weather.** `--ui-test-weather`, whose reading is made up and starts
at the hour the frame is shot. The sheet is as the badge on the map opens it,
with Apple's mark and legal link at the top. An iPad's also reaches the
daylight card, where sunset is always an hour and a half off.

**10, the share card.** `--ui-test-seed-walks=FullLoop,HalfLoop`, and all the
stamped photographs. The hike is renamed *Königssee via Kühroint*, which fits
the card's one line. The card is on the sixth photograph, with no box selected.

### Framing a map

- **Zoom with a double tap, never a pinch, because a pinch turns the map.** A
  few degrees off north, a walk six kilometres from north to south and under
  two wide fits no frame. A two-finger tap zooms out, and MapKit's one-finger
  zoom goes by any amount; neither turns it.
- **Pan with `panMap(_:from:to:)`**, which lands where it is aimed.
- **A map must settle before the shot.** `settleScreenshotMapTiles` waits until
  the tiles have replaced the loading grid and nothing on the map has changed
  for three seconds, for up to two minutes, which the maps with relief can need.
- The app itself fits a route above a sheet at its *middle*, so a frame that
  lowers the sheet has to enlarge the walk by hand.

## The route

`OpenHikes/SimulatedLocations/KoenigsseeRinnkendlsteig.gpx`: Königssee →
Kühroint → Rinnkendlsteig → St. Bartholomä. 10.7 km, from 584 m to 1426 m,
904 m of climb as the app counts it, four and three-quarter hours with the
stops in.

- **The line** is OpenStreetMap relation 222517 (`AV Weg 443`), its ways
  chained end to end, so it sits on the trail the map draws. The file carries
  the ODbL notice.
- **The heights** are from Stadia Maps' elevation service, smoothed over a ±3
  point window. Unsmoothed, they add some 200 m of noise to the climb.
- **The clock** is invented: a Tobler hiking function with three rest stops,
  which is what makes the overall and moving averages differ.

## Photographs

Frames 01, 08 and 10 import real photographs through the real library and the
real matcher. Put JPEGs in `Screenshots/Photos/` and stamp them:

```sh
Scripts/stamp-hike-photos.swift \
    OpenHikes/SimulatedLocations/KoenigsseeRinnkendlsteig.gpx \
    Screenshots/Stamped \
    Screenshots/Photos/*.jpg

Scripts/screenshots.sh
```

The stamper writes copies whose time and position are points spread evenly
along the track, in the order the files are given. The app finds a hike's
photographs by those, so an unstamped stock photograph is never offered. The
originals are not modified.

**Eight of them, and the order counts.** The hero pins the first, third, sixth
and eighth, and the share card stands on the sixth, a viewing platform with
the lake below.

**Licensing is the part to get right.** These end up in a public store listing,
so they have to be photographs there is a right to publish: your own, or CC0,
Unsplash or Pexels. Avoid CC BY, because a store screenshot has nowhere to put
the attribution it requires. `Screenshots/Photos/` and `Screenshots/Stamped/`
are both gitignored, and stock images do not belong in this repository's
history.

## The iPhone Duo set

```sh
Scripts/screenshots.sh --device-type "iPhone Duo"
```

**The inner display on its side, and only that**, 2853 × 2007: the way the
device opens. App Store Connect also takes 2007 × 2853, and the cover's
1398 × 2034 either way up, but one device's frames are one gallery, and two
orientations in it look wrong.

- **It needs hinge** (`brew install artemnovichkov/tap/hinge`), because a
  simulator boots closed. The script opens it through `Scripts/duo-pose.sh`,
  and skips the set, saying so, on a machine without hinge.
- **It needs a runtime of its own**: *The iPhone Duo* in `OPERATIONS.md`.
- **The sheet is a panel beside the map**, so it is never lowered, and *Zoom*
  fits the walk beside it.
- **XCTest captures it a pixel short each way, and lying on its side.** The
  export mends both (`Scripts/lib/fit-screenshot.swift`).
- **`XCUIScreen.main` is the cover, even when the device is open**, and
  XCTest's own two-finger gestures can go there too. A new frame shoots through
  `capture(as:of:)`, uses `ScreenshotDisplayGesture` for two fingers, and
  measures the window rather than `app.frame`
  (`OpenHikesUITests/WindowSupport.swift`).

## The iPad set

```sh
Scripts/screenshots.sh --device-type "iPad Pro 13-inch (M5)"
```

App Store Connect will not take an iPad build without this set.

- **Upright only:** the App Store shows a device's frames as one gallery, and
  two orientations in it look wrong.
- **The sheet is a panel beside the map**, as on the open Duo. Upright it is
  tall enough for the chart and the photographs at once, so frame 08 is not
  scrolled.
- **`isHittable` answers no for everything in the panel**, as on the open Duo.
  The shared helpers allow for it (`OpenHikesUITests/WindowSupport.swift`).

## The Apple Watch set

```sh
Scripts/watch-screenshots.sh
```

Five PNGs at 422 × 514, under
`Screenshots/Output/apple_watch_ultra_4_49mm_en_ie_YYYY_MM_DD/`, from a watch
simulator of its own that is paired to a companion iPhone. The first run pairs
the two, which takes some minutes more than the runs after it.

| # | Frame | What it has to say |
|---|-------|--------------------|
| 1 | `01-your-trails` | Your hikes, on your wrist |
| 2 | `02-the-trail-on-your-wrist` | The route on a real map — the reason to raise it |
| 3 | `03-how-much-is-left` | How far, how much is left, still on the trail |
| 4 | `04-recording-from-the-wrist` | It records on its own, with a heart rate |
| 5 | `05-your-iphone-s-hike` | Your iPhone's recording, driven from here |

- **A frame is a launch, not a tap**, because `simctl` cannot tap a watch.
  `frames` in the script has each one's `--ui-test-*` arguments,
  `WatchLaunchEnvironment` parses them, and `SeededWatchFixture` builds the
  state they describe, on the same Königssee walk (`SeededWatchRoute.swift`).
  The script always shoots all five.
- **The status bar shows the time of the shot.** watchOS takes no status bar
  override, and it has no light appearance to choose either.
- **`--no-pair`** is quicker and needs no companion, and puts a red crossed-out
  iPhone in every status bar.

### When the map comes out grey

A green route on a flat grey grid is MapKit's placeholder, and also what the
app looks like offline, so it reads as deliberate. The script waits for the
tiles, warms the map up to three times, and fails rather than shoot the grid.
When it does fail, the last picture it saw is
`DerivedData/WatchScreenshots/watch-map-readiness.png`.

- **Suspect the companion first.** A paired watch fetches its tiles through its
  iPhone, whose Maps the script restarts before each new try. A watch log that
  says `com.apple.nanomaps.xpc.GeoServices was invalidated` is this.
- **Give a slow connection longer:** `OPENHIKES_WATCH_MAP_SETTLE=300`, in
  seconds, in place of 120.
- **`--no-erase`** keeps the tiles the last run fetched.
- **`--no-pair`** lets the watch use its own network, at the cost above.

## The About page

The app's page at `https://openhikes.app/about/`, which is
`static/about/index.html` in the OpenHikes Web repository, shows five iPhone
frames and two watch frames, as WebP copies in its `static/about/images/`.
After a reshoot, remake them with `cwebp`, from Homebrew's `webp`, into a
checkout of OpenHikes Web, and change them there in one pull request. In the
page's order:

```sh
web=../OpenHikesWeb/static/about/images
phone=Screenshots/Output/iphone_18_pro_max_en_ie_YYYY_MM_DD
for frame in 04-following-the-trail 02-recording-a-hike \
  06-draw-your-own-trail 03-nearby-trails 05-choose-your-map; do
  cwebp -q 82 -m 6 -sharp_yuv -resize 600 0 "$phone/$frame.png" -o "$web/$frame.webp"
done
watch=Screenshots/Output/apple_watch_ultra_4_49mm_en_ie_YYYY_MM_DD
for frame in 03-how-much-is-left 04-recording-from-the-wrist; do
  cwebp -q 85 -m 6 -sharp_yuv "$watch/$frame.png" -o "$web/watch-$frame.webp"
done
```

- **Remake all seven together**, or the page shows two sets side by side.
- A frame renumbered here is renamed on the page too, in its `<img>` and in the
  `screenshot` list of the page's structured data.
- Frames 01, 08 and 10 stay off the page: they carry the stock photographs.
- The page's footer names the sources of the maps in the frames. The previews
  of the other maps are credited inside frame 05 itself.
- Each `alt` text says what a frame shows without quoting its figures, so a
  reshoot changes it only when the frame shows something else.
