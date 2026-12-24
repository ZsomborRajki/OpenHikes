#!/usr/bin/env bash

source "$(dirname "${BASH_SOURCE[0]}")/support.sh"

# CI only parse-checks Scripts/simulate-hike.sh. Its validators are what stand
# between a typo and a playback loop that divides by zero.
simulate_hike="$repository_root/Scripts/simulate-hike.sh"
# A route of its own, so these cases do not change answer when the bundled GPX
# is re-recorded: four points, enough for --points to limit.
route_gpx="$work/route.gpx"
cat > "$route_gpx" <<'GPX'
<?xml version="1.0" encoding="UTF-8"?>
<gpx version="1.1" creator="script-tests">
  <trk><trkseg>
    <trkpt lat="47.718420" lon="12.831774"><ele>533.50</ele></trkpt>
    <trkpt lat="47.718500" lon="12.831900"><ele>534.00</ele></trkpt>
    <trkpt lat="47.718600" lon="12.832100"><ele>535.00</ele></trkpt>
    <trkpt lat="47.718700" lon="12.832400"><ele>536.00</ele></trkpt>
  </trkseg></trk>
</gpx>
GPX
one_point_gpx="$work/one-point.gpx"
cat > "$one_point_gpx" <<'GPX'
<?xml version="1.0" encoding="UTF-8"?>
<gpx version="1.1" creator="script-tests">
  <trk><trkseg>
    <trkpt lat="47.718420" lon="12.831774"><ele>533.50</ele></trkpt>
  </trkseg></trk>
</gpx>
GPX

run_script "simulate-hike --dry-run summarises without moving the device" \
    "$simulate_hike" start --device "$pro_udid" --route "$route_gpx" --dry-run
check 0 \
    output+ "Waypoints: 4" \
    output+ "Playback: 12 m/s, updates every 1 s" \
    calls- "xcrun simctl location"

run_script "simulate-hike --points replays only the first points" \
    "$simulate_hike" start --device "$pro_udid" --route "$route_gpx" --points 2 --dry-run
check 0 output+ "Waypoints: 2"

# --full is `--points 0`, and the distinction matters: 0 is the only value that
# means the whole track, since 1 is refused and everything else is a ceiling.
run_script "simulate-hike --full replays the whole track" \
    "$simulate_hike" start --device "$pro_udid" --route "$route_gpx" --points 2 --full --dry-run
check 0 output+ "Waypoints: 4"

# Long enough that the list of waypoints overfills a pipe's 64 KB, so a reader
# that stops after the first line fails the writer.
long_route_gpx="$work/long-route.gpx"
awk 'BEGIN {
    print "<gpx version=\"1.1\" creator=\"script-tests\"><trk><trkseg>"
    for (i = 0; i < 8000; i++) {
        printf "<trkpt lat=\"47.%06d\" lon=\"12.%06d\"/>\n", 500000 + i, 600000 + i
    }
    print "</trkseg></trk></gpx>"
}' > "$long_route_gpx"
run_script "simulate-hike --full summarises a route of thousands of points" \
    "$simulate_hike" start --device "$pro_udid" --route "$long_route_gpx" --full --dry-run
check 0 output+ "Waypoints: 8000 (47.500000,12.600000 -> 47.507999,12.607999)"

run_script "simulate-hike hands the waypoints and the playback options to simctl" \
    "$simulate_hike" start --device "$pro_udid" --route "$route_gpx" --speed 4 --interval 2
check 0 calls+ "xcrun simctl location $pro_udid start --speed=4 --interval=2 -"

# The zero tests are numeric on purpose: a textual comparison lets "0.0" and
# "00" through, and both divide by zero when the playback loop derives its step.
run_script "simulate-hike refuses a speed of zero" \
    "$simulate_hike" start --device "$pro_udid" --route "$route_gpx" --speed 0.0
check 2 \
    output+ "--speed must be a positive number" \
    calls- "xcrun simctl location"

run_script "simulate-hike refuses a speed that is not a number" \
    "$simulate_hike" start --device "$pro_udid" --route "$route_gpx" --speed fast
check 2 output+ "--speed must be a positive number"

run_script "simulate-hike refuses an interval of zero" \
    "$simulate_hike" start --device "$pro_udid" --route "$route_gpx" --interval 00
check 2 output+ "--interval must be a positive number"

# The floor is two points, and 0 is the whole route.
run_script "simulate-hike refuses a single-point replay" \
    "$simulate_hike" start --device "$pro_udid" --route "$route_gpx" --points 1
check 2 output+ "at least 2"

run_script "simulate-hike refuses a fractional point count" \
    "$simulate_hike" start --device "$pro_udid" --route "$route_gpx" --points 2.5
check 2 output+ "--points must be an integer"

run_script "simulate-hike refuses an option with no value" \
    "$simulate_hike" start --device
check 2 output+ "Missing value for --device"

run_script "simulate-hike refuses an unknown option" \
    "$simulate_hike" start --device "$pro_udid" --backwards
check 2 output+ "Unknown option: --backwards"

run_script "simulate-hike refuses an action it does not have" \
    "$simulate_hike" rewind --device "$pro_udid"
check 2 output+ "Unknown action: rewind"

run_script "simulate-hike reports a route file that is not there" \
    "$simulate_hike" start --device "$pro_udid" --route "$work/no-such-route.gpx"
check 1 output+ "GPX route not found"

broken_gpx="$work/broken.gpx"
echo '<gpx version="1.1"><trk><trkseg><trkpt lat="47.718420" lon="12.831774"></trkseg></trk></gpx>' > "$broken_gpx"
run_script "simulate-hike says why it cannot read a broken route file" \
    "$simulate_hike" start --device "$pro_udid" --route "$broken_gpx"
check 1 \
    output+ "parser error" \
    output+ "$broken_gpx is not a readable GPX file" \
    calls- "xcrun simctl location"

# A track with one point parses, summarises and would then ask simctl to
# interpolate between a place and itself.
run_script "simulate-hike refuses a track with one point" \
    "$simulate_hike" start --device "$pro_udid" --route "$one_point_gpx" --dry-run
check 1 \
    output+ "at least two track points" \
    calls- "xcrun simctl location"

run_script "simulate-hike stop clears the simulated location" \
    "$simulate_hike" stop --device "$pro_udid"
check 0 \
    calls+ "xcrun simctl location $pro_udid clear" \
    output+ "Cleared simulated location"

# Stop's own --dry-run branch comes before every check the start path makes.
run_script "simulate-hike stop --dry-run touches nothing" \
    "$simulate_hike" stop --device "$pro_udid" --dry-run
check 0 \
    output+ "Would clear simulated location on $pro_udid" \
    calls- "xcrun simctl location"

run_script "simulate-hike --help prints the usage without touching a device" \
    "$simulate_hike" --help
check 0 \
    output+ "Usage: Scripts/simulate-hike.sh" \
    calls- "xcrun simctl location"
