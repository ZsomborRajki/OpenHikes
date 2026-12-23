#!/usr/bin/env bash
#
# The Apple Watch App Store screenshots, from a clean simulator to a folder of
# PNGs. The watch half of Scripts/screenshots.sh.
#
# `simctl` can install, launch and photograph a watch app but cannot tap one, so
# each frame is a *launch*: the app is started once per frame with that frame's
# `--ui-test-*` arguments, which `WatchLaunchEnvironment` parses and
# `SeededWatchFixture` turns into the state they describe. A `--ui-testing`
# launch does not activate `WCSession`, so no figure in a frame comes from a
# link.
#
# *The Apple Watch set* in Screenshots/README.md has the frames, and what a
# watch simulator does not allow: a pinned status bar and a light appearance.
#
# Three things decide the order of what follows:
#
#   - **Location is granted before the first launch.** Nothing in `simctl` can
#     dismiss a watchOS permission alert, and once one is up the only way out is
#     an erase.
#   - **The watch is paired to an iPhone.** An unpaired one draws a red
#     crossed-out iPhone in its status bar, in every frame. `--no-pair` skips
#     the pairing and wears the glyph.
#   - **That iPhone's Maps is started once the watch is up, from a stop, and
#     again when the map still does not draw.** A paired watch fetches its map
#     tiles through its companion, whose maps stack runs only once Maps has been
#     opened. A Maps launched before the watch booted, or left running by the
#     run before, can answer an erased watch nothing, and restarting it is what
#     gets the tiles; why is not known. See `warm_up`.
#

set -euo pipefail

repository_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# For the companion phone only. The watch is resolved by `watch_udid` below.
# shellcheck source=lib/simulator.sh
source "$repository_root/Scripts/lib/simulator.sh"
# The companion is cloned from a settled template, so its first boot downloads
# nothing.
# shellcheck source=lib/simulator-templates.sh
source "$repository_root/Scripts/lib/simulator-templates.sh"
# shellcheck source=lib/screenshot-output.sh
source "$repository_root/Scripts/lib/screenshot-output.sh"
# shellcheck source=lib/watch-screenshot-map.sh
source "$repository_root/Scripts/lib/watch-screenshot-map.sh"
# shellcheck source=lib/args.sh
source "$repository_root/Scripts/lib/args.sh"
project="$repository_root/OpenHikes.xcodeproj"
scheme="OpenHikesWatch"

device_name="${OPENHIKES_WATCH_SCREENSHOT_DEVICE:-OpenHikes Watch Screenshots}"
device_type="${OPENHIKES_WATCH_SCREENSHOT_DEVICE_TYPE:-Apple Watch Ultra 4 (49mm)}"
output_root="$repository_root/Screenshots/Output"
clean_output=false
export OPENHIKES_SCREENSHOT_DATE="${OPENHIKES_SCREENSHOT_DATE:-$(date -u +%F)}"
derived_data="$repository_root/DerivedData/WatchScreenshots"
app_bundle_id="tappium.com.OpenHikes.watchkitapp"
companion_name="${OPENHIKES_WATCH_COMPANION_DEVICE:-OpenHikes Watch Companion}"
companion_type="${OPENHIKES_WATCH_COMPANION_TYPE:-iPhone 18 Pro}"
# English and metric. en_US is imperial, and en_GB prints road distances in
# miles, which this app honours. Pinned, because a simulator inherits the host's
# region, and with no option for another: one English set serves the listing in
# every language.
readonly locale_id="en_IE"
keep_device=false
skip_build=false
skip_pair=false
skip_erase=false
# How long a launch is given to settle before it is photographed: a freshly
# booted watch draws the red crossed-out iPhone until it has settled with its
# companion. `simctl list pairs` reports `connected` throughout that window, so
# a wait is what there is.
settle_seconds="${OPENHIKES_WATCH_SETTLE:-15}"
# The deadline for a frame with a map on it. Until the tiles land, from a cold
# cache every time, the map is the green route on MapKit's grey placeholder
# grid, which is also what the app looks like offline. The actual pixels are
# polled, and the last failed frame is kept beside the build log if the deadline
# expires.
map_settle_seconds="${OPENHIKES_WATCH_MAP_SETTLE:-120}"
# How long a frame waits for the pair to report `connected` before going ahead
# without it, which costs the unpaired glyph in a store frame.
pair_wait_seconds="${OPENHIKES_WATCH_PAIR_WAIT:-45}"
# How long a *newly paired* run waits before capturing anything. Only ever paid
# on a first run — see `warm_up`.
sync_wait_seconds="${OPENHIKES_WATCH_SYNC_WAIT:-120}"

usage() {
    cat <<'EOF'
Usage: Scripts/watch-screenshots.sh [options]

Captures the Apple Watch App Store screenshot set on a dedicated simulator.

Options:
  --output <dir>     Output root (default: Screenshots/Output). Raw PNGs
                     go in a device/locale/date folder.
  --clean            Remove previously marked capture sets after warm-up.
  --device <name>    Simulator name to create and reuse
  --device-type <t>  Simulator device type
                     (default: Apple Watch Ultra 4 (49mm))
  --settle <n>       Seconds to let a text-only frame settle (default: 15).
                     Map frames require loaded pixels to stay unchanged for
                     this interval, up to OPENHIKES_WATCH_MAP_SETTLE (120 s).
  --no-build         Reuse the last build in DerivedData/WatchScreenshots
  --no-pair          Do not pair a companion iPhone. Quicker — it builds the
                     watch scheme alone rather than the whole app — but every
                     frame carries the unpaired-iPhone glyph in its status bar.
  --no-erase         Reuse the simulator as it is. Trades the clean-slate
                     guarantee for MapKit's tile cache, which is what a map
                     frame needs when a cold fetch is being throttled — see
                     "When the map comes out grey" in Screenshots/README.md.
  --keep             Leave the simulators booted afterwards
  -h, --help         Show this help

The simulator is erased before every run, so a capture never inherits a photo
library, a location or a permission answer from an earlier one. It does not
inherit MapKit's tile cache either, which is the one place that costs
something — see --no-erase.
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --output) require_value "$1" "${2:-}"; output_root="$2"; shift 2 ;;
        --clean) clean_output=true; shift ;;
        --device) require_value "$1" "${2:-}"; device_name="$2"; shift 2 ;;
        --device-type) require_value "$1" "${2:-}"; device_type="$2"; shift 2 ;;
        --settle) require_value "$1" "${2:-}"; settle_seconds="$2"; shift 2 ;;
        --no-build) skip_build=true; shift ;;
        --no-pair) skip_pair=true; shift ;;
        --no-erase) skip_erase=true; shift ;;
        --keep) keep_device=true; shift ;;
        -h|--help) usage; exit 0 ;;
        *) echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
    esac
done

if [[ ! "$map_settle_seconds" =~ ^[0-9]+$ || ! "$settle_seconds" =~ ^[0-9]+$ ]]; then
    echo "Watch settling intervals must be whole numbers of seconds." >&2
    exit 2
fi

output_dir="$(screenshot_output_directory "$output_root" "$device_type" "$locale_id")" || exit $?

# The frames, in upload order: "<name>|<settle seconds or map>|<launch arguments>".
#
# The map token selects pixel readiness in both warm-up and capture; the other
# frames draw text and use `settle_seconds`. The order is the listing's.
#
# `--ui-testing` gates every other flag, so it is on every line.
frames=(
    "01-your-trails|$settle_seconds|--ui-testing --ui-test-screen=trails --ui-test-queued-walks=1"
    "02-the-trail-on-your-wrist|map|--ui-testing --ui-test-screen=map --ui-test-follow=0.38"
    "03-how-much-is-left|$settle_seconds|--ui-testing --ui-test-screen=figures --ui-test-follow=0.38"
    "04-recording-from-the-wrist|$settle_seconds|--ui-testing --ui-test-screen=record --ui-test-recording=running"
    "05-your-iphone-s-hike|$settle_seconds|--ui-testing --ui-test-screen=record --ui-test-phone-recording=running"
)

# Name to UDID, for watchOS. Separate from Scripts/lib/simulator.sh's, which
# reads the iOS sections alone: an iPhone and an Apple Watch can share a name.
watch_udid() {
    local wanted="$1" devices matches booted
    devices="$(xcrun simctl list devices available 2>/dev/null \
        | awk '/^--/ { watch = ($0 ~ /^-- watchOS /); next } watch' \
        | sed -nE 's/^[[:space:]]+(.+) \(([0-9A-Fa-f-]{36})\) \(([^()]+)\)[[:space:]]*$/\2\t\3\t\1/p')"
    [[ -n "$devices" ]] || return 1
    matches="$(printf '%s\n' "$devices" | awk -F'\t' -v name="$wanted" '$3 == name')"
    [[ -n "$matches" ]] || return 1
    # `if` rather than `[[ … ]] && …`: under `set -e` a test that fails, the
    # common case here, would take the whole script down.
    booted="$(printf '%s\n' "$matches" | awk -F'\t' '$2 == "Booted"')"
    if [[ -n "$booted" ]]; then
        matches="$booted"
    fi
    if (( $(printf '%s\n' "$matches" | wc -l) > 1 )); then
        echo "More than one available watchOS simulator named '$wanted'." >&2
        echo "Delete one, or pass --device with another name." >&2
        return 2
    fi
    printf '%s\n' "$matches" | cut -f1
}

# `|| resolution=$?` rather than `|| true`: `watch_udid` answers 2 for a name
# that matches more than one device, and swallowing that would create a third.
resolution=0
udid="$(watch_udid "$device_name")" || resolution=$?
if (( resolution > 1 )); then
    exit "$resolution"
fi
if [[ -z "$udid" ]]; then
    # The newest watchOS runtime installed, so the frames show the current
    # system chrome rather than whatever old runtime is installed beside it.
    runtime="$(newest_simulator_runtime watchOS "$device_type")"
    [[ -n "$runtime" ]] || { echo "No watchOS simulator runtime installed." >&2; exit 1; }
    echo "Creating '$device_name' ($device_type on ${runtime##*.})"
    udid="$(xcrun simctl create "$device_name" "$device_type" "$runtime")"
fi
echo "Simulator: $device_name ($udid)"

# Every pair this watch is already half of.
watch_pairs() {
    xcrun simctl list pairs \
        | awk -v watch="$udid" '
            /^[0-9A-Fa-f-]{36} \(/ { pair = $1; next }
            $0 ~ watch && pair != "" { print pair; pair = "" }'
}

# Whether *this* watch's pair reports `connected`. A grep over the whole listing
# would be answered by any other pair on the machine.
pair_is_connected() {
    xcrun simctl list pairs \
        | awk -v watch="$udid" '
            /^[0-9A-Fa-f-]{36} \(/ { connected = ($0 ~ /\(active, connected\)/); next }
            connected && $0 ~ watch { found = 1 }
            END { exit(found ? 0 : 1) }'
}

# Whether this watch is already paired to this companion.
#
# **An existing correct pair is left alone, and that is not an optimisation.**
# Pairing again forces a fresh sync, and for a minute or more a watch in the
# middle of one reports no companion and starves MapKit. The pair survives the
# erase above, so on every run after the first there is nothing to do.
is_paired_to_companion() {
    xcrun simctl list pairs \
        | awk -v watch="$udid" -v phone="$companion_udid" '
            /^[0-9A-Fa-f-]{36} \(/ { seen_watch = 0; next }
            $0 ~ watch { seen_watch = 1; next }
            seen_watch && $0 ~ phone { found = 1 }
            END { exit(found ? 0 : 1) }'
}

# Erasing a booted device is a shutdown in disguise, so the order matters.
if [[ "$skip_erase" == false ]]; then
    xcrun simctl shutdown "$udid" 2>/dev/null || true
    xcrun simctl erase "$udid"
fi

if [[ "$skip_pair" == false ]]; then
    companion_udid="$(resolve_simulator_udid "$companion_name" 2>/dev/null || true)"
    if [[ -z "$companion_udid" ]]; then
        phone_runtime="$(newest_simulator_runtime iOS "$companion_type")"
        if [[ -z "$phone_runtime" ]]; then
            echo "No iOS simulator runtime installed; continuing unpaired." >&2
            skip_pair=true
        elif companion_template="$(simulator_template "$companion_type" "$phone_runtime")" \
            && companion_udid="$(clone_simulator_template "$companion_template" "$companion_name")"; then
            echo "Cloned '$companion_name' ($companion_type) from its template"
        else
            echo "Creating '$companion_name' ($companion_type)"
            companion_udid="$(xcrun simctl create \
                "$companion_name" "$companion_type" "$phone_runtime")"
        fi
    fi
fi

# Boots a device if it is not booted already, and waits either way.
ensure_booted() {
    xcrun simctl boot "$1" 2>/dev/null || true
    xcrun simctl bootstatus "$1" -b >/dev/null
}

just_paired=false
if [[ "$skip_pair" == false ]] && ! is_paired_to_companion; then
    # Only when the pairing is actually wrong. Any *other* pair has to go first:
    # a watch cannot be paired twice, and one naming a phone that has since been
    # deleted is still listed as active and still refuses a new pair.
    echo "Pairing with '$companion_name'…"
    just_paired=true
    while read -r pair; do
        [[ -n "$pair" ]] || continue
        xcrun simctl unpair "$pair" 2>/dev/null || true
    done < <(watch_pairs)
    xcrun simctl shutdown "$companion_udid" 2>/dev/null || true
    xcrun simctl pair "$udid" "$companion_udid" >/dev/null
fi

if [[ "$skip_pair" == false ]]; then
    # The phone first, then the watch. Pairing makes the watch restart to sync,
    # and that can take a watch booted first down *after* its own `bootstatus`
    # returned.
    ensure_booted "$companion_udid"
fi

ensure_booted "$udid"

if [[ "$skip_pair" == false ]]; then
    # The glyph is drawn until the pair reports `connected`.
    for _ in $(seq 1 30); do
        if pair_is_connected; then
            break
        fi
        sleep 1
    done
    if ! pair_is_connected; then
        echo "The pair never connected; frames will carry the unpaired glyph." >&2
    fi
    # Again, because the sync above can have restarted it since.
    ensure_booted "$udid"
    # Only now, with the watch up, and from a stop: see this file's header.
    restart_companion_maps
fi

# After the erase, which takes these with everything else, and before the first
# launch, which is the one that reads them. No reboot is needed: a watchOS app
# resolves its locale at launch, and every frame here is its own launch.
xcrun simctl spawn "$udid" defaults write -g AppleLocale -string "$locale_id"
xcrun simctl spawn "$udid" defaults write -g AppleLanguages \
    -array "${locale_id//_/-}"

# **A paired watch app has to have its phone app installed too.** watchOS
# mirrors the companion's app list, so a watch app whose phone app is missing is
# an orphan, and the pairing sync *deletes it* some minutes in, in the middle of
# a capture. `simctl launch` then answers `FBSOpenApplicationServiceErrorDomain`
# code 4. So the paired path builds the `OpenHikes` scheme, installs
# `OpenHikes.app` on the phone, and installs the watch app out of that bundle.
# Unpaired there is no sync, and the watch scheme alone is quicker.
if [[ "$skip_pair" == false ]]; then
    build_scheme="OpenHikes"
    build_destination="platform=iOS Simulator,id=$companion_udid"
    phone_app="$derived_data/Build/Products/Debug-iphonesimulator/OpenHikes.app"
    app="$phone_app/Watch/OpenHikesWatch.app"
else
    build_scheme="$scheme"
    build_destination="platform=watchOS Simulator,id=$udid"
    phone_app=""
    app="$derived_data/Build/Products/Debug-watchsimulator/OpenHikesWatch.app"
fi

if [[ "$skip_build" == false ]]; then
    echo "Building ${build_scheme}…"
    # `>` does not create a directory, and on a clean checkout there is none
    # yet.
    mkdir -p "$(dirname "$derived_data")"
    xcodebuild build \
        -project "$project" \
        -scheme "$build_scheme" \
        -destination "$build_destination" \
        -derivedDataPath "$derived_data" \
        -skipPackagePluginValidation \
        > "$derived_data.log" 2>&1 \
        || { echo "Build failed; see $derived_data.log" >&2; exit 1; }
fi

[[ -d "$app" ]] || { echo "No built app at $app. Drop --no-build." >&2; exit 1; }

if [[ -n "$phone_app" ]]; then
    xcrun simctl install "$companion_udid" "$phone_app"
fi
xcrun simctl install "$udid" "$app"
# Before the first launch, deliberately: see this file's header.
xcrun simctl privacy "$udid" grant location-always "$app_bundle_id"

# Launches one frame, retrying a refusal: `simctl launch` answers
# `FBSOpenApplicationServiceErrorDomain` code 4 while the previous instance has
# not finished going away.
launch_frame() {
    local arguments="$1" attempt
    for attempt in 1 2 3; do
        # shellcheck disable=SC2086 # the arguments are a deliberate word list
        if xcrun simctl launch "$udid" "$app_bundle_id" $arguments >/dev/null 2>&1; then
            return 0
        fi
        sleep "$attempt"
    done
    echo "Could not launch the app with: $arguments" >&2
    return 1
}

# Blocks until the pair reports `connected`, or gives up quietly. Called before
# every frame, because the pairing sync restarts the watch a little after a pair
# is made, and a set captured across that has the glyph on some frames only.
wait_for_pair() {
    local _
    [[ "$skip_pair" == false ]] || return 0
    for _ in $(seq 1 "$pair_wait_seconds"); do
        if pair_is_connected; then
            return 0
        fi
        sleep 1
    done
    return 0
}

prepare_watch_map_checker
warm_up
frame_numbers=()
for entry in "${frames[@]}"; do frame_numbers+=("${entry:0:2}"); done
screenshot_prepare_output "$output_root" "$output_dir" "$clean_output" "${frame_numbers[@]}"
capture

shopt -s nullglob
captured=("$output_dir"/*.png)
if [[ ${#captured[@]} -eq 0 ]]; then
    echo "No screenshots were captured — check the run above." >&2
    exit 1
fi
echo "Exported to $output_dir"
for shot in "${captured[@]}"; do
    size="$(/usr/bin/sips -g pixelWidth -g pixelHeight "$shot" 2>/dev/null \
        | awk '/pixel/ { printf "%s ", $2 }')"
    printf '  %-40s %s\n' "$(basename "$shot")" "$size"
done
echo "${#captured[@]} screenshot(s) in $output_dir"

if [[ "$keep_device" == false ]]; then
    xcrun simctl shutdown "$udid"
    if [[ "$skip_pair" == false ]]; then
        xcrun simctl shutdown "$companion_udid" 2>/dev/null || true
    fi
fi
