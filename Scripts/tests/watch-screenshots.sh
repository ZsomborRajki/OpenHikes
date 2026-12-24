#!/usr/bin/env bash

source "$(dirname "${BASH_SOURCE[0]}")/support.sh"

run_script "watch-screenshots needs a value with --output" \
    "$repository_root/Scripts/watch-screenshots.sh" --output --no-pair
if expect_status 2 && expect_contains "$output" "Missing value for --output" "the error"; then
    if [[ -z "$calls" ]]; then pass; else fail "called something first" "$calls"; fi
fi

fit_work="$work/fit"
mkdir -p "$fit_work"

# A green route on a loading grid is not a ready watch map. Make three maps
# with the same route: loaded terrain, no terrain, and a substantial missing
# tile band. None includes the watch's title or buttons in the sampled area.
cat > "$fit_work/watch-map.swift" <<'SWIFT'
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let directory = URL(fileURLWithPath: CommandLine.arguments[1])
for name in ["loaded", "grid", "partial"] {
    let context = CGContext(
        data: nil, width: 422, height: 514, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
    )!
    let grid = CGColor(red: 0.16, green: 0.18, blue: 0.19, alpha: 1)
    let terrain = CGColor(red: 0.12, green: 0.2, blue: 0.3, alpha: 1)
    context.setFillColor(name == "grid" ? grid : terrain)
    context.fill(CGRect(x: 0, y: 0, width: 422, height: 514))
    if name == "partial" {
        context.setFillColor(grid)
        context.fill(CGRect(x: 0, y: 200, width: 422, height: 80))
    }
    context.setStrokeColor(CGColor(red: 0, green: 0.6, blue: 0.2, alpha: 1))
    context.setLineWidth(8)
    context.move(to: CGPoint(x: 200, y: 100))
    context.addLine(to: CGPoint(x: 240, y: 400))
    context.strokePath()
    let url = directory.appendingPathComponent("watch-\(name).png")
    let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, context.makeImage()!, nil)
    guard CGImageDestinationFinalize(destination) else { fatalError("cannot write map fixture") }
}
SWIFT
swift "$fit_work/watch-map.swift" "$fit_work"
watch_map_check="$fit_work/watch-map-readiness"
swiftc -O -o "$watch_map_check" "$repository_root/Scripts/lib/watch-map-readiness.swift"
run_script "watch map readiness accepts loaded terrain" "$watch_map_check" "$fit_work/watch-loaded.png"
if expect_status 0; then pass; fi
for incomplete in grid partial; do
    run_script "watch map readiness rejects $incomplete tiles despite the visible route" \
        "$watch_map_check" "$fit_work/watch-$incomplete.png"
    if expect_status 1; then pass; fi
done
run_script "watch map readiness rejects an unreadable capture" "$watch_map_check" "$fit_work/missing.png"
if expect_status 2; then pass; fi

# Exercise camera/status-bar changes with a simulated poll clock; no watch
# simulator or wall-clock sleep belongs in a script gate.
cat > "$work/watch-poll-fixture.sh" <<'BASH'
#!/usr/bin/env bash
set -euo pipefail
source "$1"
derived_data="$2"
mode="$3"
mkdir -p "$derived_data"
map_checker="$derived_data/checker"
cat > "$map_checker" <<'CHECKER'
#!/bin/bash
if [[ "$(cat "$1")" == grid ]]; then exit 1; fi
cat "$1"
CHECKER
chmod +x "$map_checker"
udid=stub-watch
map_settle_seconds=12
settle_seconds=4
polls=0
# Unset first, or bash goes on adding the real seconds to the simulated ones.
unset SECONDS
SECONDS=0
xcrun() {
    polls=$((polls + 1))
    if [[ "$mode" == capture-timeout || ( "$mode" == capture-retry && $polls -eq 1 ) ]]; then
        echo "watch temporarily unavailable" >&2
        return 1
    fi
    local pixels=ready-a
    if [[ "$mode" == timeout || $polls -le 2 ]]; then pixels=grid
    elif (( polls >= 5 )); then pixels=ready-b
    fi
    printf '%s\n' "$pixels" > "${!#}"
}
sleep() { SECONDS=$((SECONDS + $1)); }
status=0
wait_for_map || status=$?
printf 'polls=%s\n' "$polls"
cat "$derived_data/watch-map-readiness.png"
exit "$status"
BASH
run_script "watch map capture waits through loading and a later camera or status-bar change" \
    bash "$work/watch-poll-fixture.sh" "$repository_root/Scripts/lib/watch-screenshot-map.sh" \
    "$work/watch-poll" ready
if expect_status 0 && expect_contains "$output" "polls=7" "the poll count" \
    && expect_contains "$output" "ready-b" "the final verified frame"; then pass; fi
run_script "watch map timeout retains the last loading frame as evidence" \
    bash "$work/watch-poll-fixture.sh" "$repository_root/Scripts/lib/watch-screenshot-map.sh" \
    "$work/watch-poll" timeout
if expect_status 1 && expect_contains "$output" "last frame:" "the error" \
    && expect_contains "$output" "grid" "the retained frame"; then pass; fi
run_script "watch map polling retries a transient screenshot failure" \
    bash "$work/watch-poll-fixture.sh" "$repository_root/Scripts/lib/watch-screenshot-map.sh" \
    "$work/watch-poll" capture-retry
if expect_status 0 && expect_contains "$output" "polls=7" "the poll count" \
    && expect_contains "$output" "ready-b" "the final verified frame"; then pass; fi
run_script "watch map capture failures report their cause at the deadline" \
    bash "$work/watch-poll-fixture.sh" "$repository_root/Scripts/lib/watch-screenshot-map.sh" \
    "$work/watch-poll" capture-timeout
if expect_status 1 && expect_contains "$output" "Could not capture the watch map" "the error" \
    && expect_contains "$output" "watch temporarily unavailable" "the capture failure"; then pass; fi

# Renaming or adding a map frame must preserve both warm-up and verification.
cat > "$work/watch-frame-fixture.sh" <<'BASH'
#!/usr/bin/env bash
set -euo pipefail
source "$1"
derived_data="$2"
output_dir="$2/output"
mkdir -p "$output_dir"
frames=('01-renamed-map|map|first-map' '02-another-map|map|second-map' '03-figures|0|figures')
just_paired=false
udid=stub-watch
app_bundle_id=stub-bundle
launch_frame() { printf 'launch %s\n' "$1"; }
wait_for_pair() { :; }
wait_for_map() { echo verified; echo verified-map > "$derived_data/watch-map-readiness.png"; }
xcrun() { if [[ "$*" == *screenshot* ]]; then echo text-frame > "${!#}"; fi; }
sleep() { if [[ "$1" != 0 ]]; then echo "unexpected blind delay: $1"; return 1; fi; }
warm_up
capture
for shot in "$output_dir"/*.png; do printf '%s: %s\n' "${shot##*/}" "$(cat "$shot")"; done
BASH
run_script "watch warm-up and capture verify renamed and additional map frames by metadata" \
    bash "$work/watch-frame-fixture.sh" "$repository_root/Scripts/lib/watch-screenshot-map.sh" "$work/watch-frames"
if expect_status 0 \
    && expect_contains "$output" "01-renamed-map.png: verified-map" "the renamed map" \
    && expect_contains "$output" "02-another-map.png: verified-map" "the additional map" \
    && expect_contains "$output" "03-figures.png: text-frame" "the text frame"; then
    if [[ "$(printf '%s\n' "$output" | grep -c '^verified$')" == 4 ]]; then pass
    else fail "each map should be verified in warm-up and capture" "$output"; fi
fi

# A map that does not draw is warmed again, with the companion's Maps restarted
# between, a bounded number of times. STUB_MAP_FAILURES is how many waits fail
# before one succeeds.
cat > "$work/watch-warm-up-fixture.sh" <<'BASH'
#!/usr/bin/env bash
set -euo pipefail
source "$1"
derived_data="$2"
mkdir -p "$derived_data"
# The restart discards what its commands print, so the stub keeps a list.
: > "$derived_data/maps-calls.log"
trap 'cat "$derived_data/maps-calls.log"' EXIT
frames=('01-the-map|map|the-map' '02-figures|0|figures')
just_paired=false
skip_pair="$3"
udid=stub-watch
companion_udid=stub-phone
app_bundle_id=stub-bundle
waits=0
launch_frame() { printf 'launch %s\n' "$1"; }
wait_for_map() {
    waits=$((waits + 1))
    if (( waits <= STUB_MAP_FAILURES )); then echo "no map"; return 1; fi
    echo verified
}
xcrun() {
    if [[ "$*" == *com.apple.Maps* ]]; then printf 'maps %s %s\n' "$2" "$3" >> "$derived_data/maps-calls.log"; fi
}
warm_up
echo "warmed after $waits wait(s)"
BASH
STUB_MAP_FAILURES=1 \
    run_script "watch warm-up restarts the companion's Maps and warms a map that did not draw again" \
    bash "$work/watch-warm-up-fixture.sh" "$repository_root/Scripts/lib/watch-screenshot-map.sh" \
    "$work/watch-warm-up" false
if expect_status 0 \
    && expect_contains "$output" "warmed after 2 wait(s)" "the output" \
    && expect_contains "$output" "maps terminate stub-phone" "the restart" \
    && expect_contains "$output" "maps launch stub-phone" "the restart"; then
    if [[ "$(printf '%s\n' "$output" | grep -c '^launch the-map$')" == 2 ]]; then pass
    else fail "the map frame should be launched once for each wait" "$output"; fi
fi
STUB_MAP_FAILURES=0 \
    run_script "watch warm-up leaves the companion's Maps alone when the map draws" \
    bash "$work/watch-warm-up-fixture.sh" "$repository_root/Scripts/lib/watch-screenshot-map.sh" \
    "$work/watch-warm-up" false
if expect_status 0 \
    && expect_contains "$output" "warmed after 1 wait(s)" "the output" \
    && expect_absent "$output" "maps " "the output"; then pass; fi
STUB_MAP_FAILURES=9 \
    run_script "watch warm-up gives up on a map that never draws, after three waits" \
    bash "$work/watch-warm-up-fixture.sh" "$repository_root/Scripts/lib/watch-screenshot-map.sh" \
    "$work/watch-warm-up" false
if expect_status 1 && expect_absent "$output" "warmed after" "the output"; then
    if [[ "$(printf '%s\n' "$output" | grep -c '^no map$')" == 3 \
        && "$(printf '%s\n' "$output" | grep -c '^maps launch stub-phone$')" == 2 ]]; then pass
    else fail "expected three waits with Maps restarted between them" "$output"; fi
fi
STUB_MAP_FAILURES=1 \
    run_script "watch warm-up warms an unpaired watch's map again without a companion to restart" \
    bash "$work/watch-warm-up-fixture.sh" "$repository_root/Scripts/lib/watch-screenshot-map.sh" \
    "$work/watch-warm-up" true
if expect_status 0 \
    && expect_contains "$output" "warmed after 2 wait(s)" "the output" \
    && expect_absent "$output" "maps " "the output"; then pass; fi
