#!/usr/bin/env bash
#
# The App Store screenshot capture, sourced by Scripts/screenshots.sh, which
# calls `screenshots_main "$@"`. Not executable on its own.
#
# App Store Connect wants one iPhone set at 6.9", so this pins itself to an
# iPhone 18 Pro Max, whose screenshots come out at 1320 x 2868. A set captured
# on a narrower device is not taken for that slot.
#
# ## The iPhone Duo
#
# The Duo has a slot of its own, and its set is shot on the inner display, 2853
# × 2007, on its side, the way it opens. `--device-type "iPhone Duo"` opens the
# device first, through Scripts/duo-pose.sh, since a simulator boots closed.
# Opening needs hinge, an optional tool (Scripts/lib/hinge.sh): on a machine
# without it the set is skipped, and said to be, before a device is touched.
# XCTest captures the inner display a pixel short each way and stores a
# landscape frame on its side, so every exported frame goes through
# Scripts/lib/fit-screenshot.swift.
#
# ## The iPad
#
# An app that runs on iPad is not taken without a 13-inch iPad set, and
# `--device-type "iPad Pro 13-inch (M5)"` shoots one at 2064 × 2752: upright and
# only upright, because the App Store draws a device's frames as one gallery.
#
# ## A device of its own, started clean
#
# A used simulator's tile cache, photo library and simulated location all show
# up in a screenshot. So the capture creates its own device, named below, and
# starts it clean before every run, as a fresh clone of a settled template
# rather than an erase (Scripts/lib/simulator-templates.sh says what an erase
# costs). A device passed by UDID is erased in place instead: replacing it would
# hand back a different UDID.
#
# ## The status bar
#
# Overridden to Apple's own 9:41 with full bars, on every run, because a clean
# device has no override. The battery is full and *discharging*, not `charged`,
# which draws a green battery with a bolt through it.
#
# ## Appearance and locale
#
# Dark appearance and `screenshot_locale`, both set before the first launch. A
# simulator inherits the host's region, and every figure in this app is
# formatted through it.

screenshots_lib_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repository_root="$(cd "$screenshots_lib_dir/../.." && pwd)"
# The repository's own name-to-UDID resolution.
# shellcheck source=simulator.sh
source "$screenshots_lib_dir/simulator.sh"
# shellcheck source=simulator-templates.sh
source "$screenshots_lib_dir/simulator-templates.sh"
# shellcheck source=xcodebuild-output.sh
source "$screenshots_lib_dir/xcodebuild-output.sh"
# shellcheck source=hinge.sh
source "$screenshots_lib_dir/hinge.sh"
# shellcheck source=screenshot-output.sh
source "$screenshots_lib_dir/screenshot-output.sh"
# shellcheck source=args.sh
source "$screenshots_lib_dir/args.sh"

readonly screenshot_project="$repository_root/OpenHikes.xcodeproj"
readonly screenshot_scheme="OpenHikesUI"
readonly screenshot_suite="OpenHikesUITests/ScreenshotUITests"
readonly screenshot_bundle_id="tappium.com.OpenHikes"

# The device types a set is shot on beside the 6.9" iPhone, one for each slot.
readonly screenshot_duo_type='iPhone Duo'
readonly screenshot_tablet_type='iPad Pro 13-inch (M5)'

# The simulator a set claims, unless --device names another: one for each
# device type, so shooting one type's set never replaces the device another
# type's is being shot on.
screenshot_default_device() {
    case "$1" in
        "$screenshot_duo_type") echo "OpenHikes Screenshots Duo" ;;
        "$screenshot_tablet_type") echo "OpenHikes Screenshots iPad" ;;
        *) echo "OpenHikes Screenshots" ;;
    esac
}

# Frame number to the test that shoots it. The number is the file name's prefix
# and the listing's order.
readonly screenshot_frames=(
    "01:testCapturesTheTrailInThreeDimensions"
    "02:testCapturesRecordingAHike"
    "03:testCapturesNearbyTrails"
    "04:testCapturesFollowingTheTrail"
    "05:testCapturesChoosingTheMap"
    "06:testCapturesDrawingATrail"
    "07:testCapturesDownloadingACountry"
    "08:testCapturesPhotosAlongTheTrail"
    "09:testCapturesTheWeather"
    "10:testCapturesSharingAHike"
)

# The frames that use the hiker's location, and are shot with it granted. Only
# these: MapKit draws the location dot on every map once the app is authorised,
# launch argument or not, so a lasting grant would put a stale dot on the
# others. The rest are shot first, with location reset to never asked. Frame 02
# is one of them because a recording walks on from where the hiker stands, and
# frame 07 because its list of countries opens nearest the hiker.
readonly screenshot_location_frames=" 02 03 04 07 "

# The locale every set is shot in: English and metric. en_US is imperial, and
# en_GB prints road distances in miles, which this app honours. The same as
# Scripts/watch-screenshots.sh: one listing, one set of conventions.
readonly screenshot_locale="en_IE"

# The frames that import the stamped photographs, and skip without them.
readonly screenshot_library_frames=" 01 08 10 "

# How long `simctl addmedia` gets for the whole stamped library. It takes half a
# minute for eight photographs on a clean device and has been seen to hang, so
# the call is bounded and a hang becomes a retry.
readonly addmedia_timeout_seconds=180

# The sizes App Store Connect takes for a frame, each way up: the 6.9" iPhone
# slot, the iPhone Duo's inner display, then the 13-inch iPad slot.
# Handed to Scripts/lib/fit-screenshot.swift, which only ever adds the pixel a
# capture came out short of one of them.
readonly screenshot_store_sizes=(
    1320x2868 2868x1320
    2007x2853 2853x2007
    2064x2752 2752x2064
)

# How long one frame may run before XCTest kills it and moves on. The slowest,
# the recording, takes a minute and a half.
readonly frame_time_allowance_seconds=300

usage() {
    cat <<EOF
Usage: $(basename "$0") [options]

Captures the App Store screenshot set, in dark appearance, on a dedicated
simulator: the 6.9" iPhone unless --device-type names another.

Options:
  --frame <nn>       Shoot only this frame (01-10); repeat for more.
  --output <dir>     Output root (default: Screenshots/Output). Raw PNGs
                     go in a folder named for the device, locale and date.
  --clean            Remove previously marked capture sets after installation.
  --photos <dir>     JPEGs to put in the simulator's photo library first
                     (default: Screenshots/Stamped; skipped when empty).
                     Stamp them with Scripts/stamp-hike-photos.swift so the
                     app's matcher can place them on the trail.
  --device <name>    Simulator name to create and reuse (default:
                     "$(screenshot_default_device '')", with Duo or iPad
                     after it for those device types)
  --prepared-device <udid>
                    Use a freshly acquired pool device without erasing it.
                    The caller owns its pool claim and releases it afterwards.
  --pool-owner <id>  Owner passed to sim-pool acquire (default: session/checkout)
  --device-type <t>  iPhone 18 Pro Max (default), $screenshot_tablet_type
                     or $screenshot_duo_type. A Duo is opened first and shot on its
                     inner display, on its side the way it opens, 2853 x 2007
                     (Scripts/duo-pose.sh). That needs hinge, and the set is
                     skipped on a machine without it.
  --derived-data <p> Build directory (default: DerivedData/Screenshots)
  --no-photos        Do not touch the photo library
  --no-retry         Do not re-run the frames that failed
  --keep             Leave the simulator booted afterwards
  -h, --help         Show this help

The simulator starts clean before every run — a fresh clone of a settled
template, or erased when --device names it by UDID — so a capture never
inherits a tile cache, a photo library or a location from an earlier one. Logs and result
bundles for the last five completed runs are kept under the derived-data
directory; the path is printed at the end of every run. Active runs are kept.
EOF
}

# The test method for a frame number, or nothing.
screenshot_test_for_frame() {
    local wanted="$1" entry
    for entry in "${screenshot_frames[@]}"; do
        if [[ "${entry%%:*}" == "$wanted" ]]; then
            printf '%s\n' "${entry#*:}"
            return 0
        fi
    done
    return 1
}

# Runs a command with a deadline. macOS ships no `timeout`, and perl's alarm
# survives the exec, so the command is killed by SIGALRM.
run_with_deadline() {
    local seconds="$1"
    shift
    /usr/bin/perl -e 'alarm shift; exec @ARGV or die "exec: $!"' "$seconds" "$@"
}

# Makes `udid` a clean device named `device_name`: a fresh clone of the template
# for its type, on the newest iOS runtime that can run that type. A device named
# by UDID is erased in place instead, and so is any device when no template can
# be settled; with no device at all, one is created.
reset_screenshot_device() {
    local runtime template clone=""
    runtime="$(newest_simulator_runtime iOS "$device_type")"
    if [[ "$device_pinned" == false && -n "$runtime" ]] \
        && template="$(simulator_template "$device_type" "$runtime")"; then
        if [[ -n "$udid" ]]; then
            if ! clone="$(replace_simulator_with_clone "$udid" "$template" "$device_name")"; then
                clone=""
                # It may have failed after deleting the device.
                udid="$(resolve_simulator_udid "$udid" 2>/dev/null)" || udid=""
            fi
        else
            clone="$(clone_simulator_template "$template" "$device_name")" || clone=""
        fi
    fi
    if [[ -n "$clone" ]]; then
        udid="$clone"
        return 0
    fi
    if [[ -z "$udid" ]]; then
        [[ -n "$runtime" ]] || { echo "No iOS simulator runtime installed." >&2; exit 1; }
        echo "Creating '$device_name' ($device_type on ${runtime##*.})"
        udid="$(xcrun simctl create "$device_name" "$device_type" "$runtime")"
        return 0
    fi
    # Erasing a booted device is a shutdown in disguise, so it goes first.
    xcrun simctl shutdown "$udid" 2>/dev/null || true
    xcrun simctl erase "$udid"
}

# Starts the device clean, boots and dresses it: status bar, locale, appearance,
# permissions and photographs. Returns non-zero only when the photo library
# could not be filled in time, which the caller answers by starting over from a
# clean device: the frames pick photographs by their position in it, so a
# half-filled one cannot be added to.
prepare_screenshot_device() {
    if [[ "$prepared_device" == false ]]; then
        reset_screenshot_device
    fi
    # `bootstatus -b` also boots a shutdown device; a pooled one is already up.
    xcrun simctl bootstatus "$udid" -b >/dev/null

    xcrun simctl status_bar "$udid" override \
        --time "9:41" \
        --dataNetwork wifi \
        --wifiMode active \
        --wifiBars 3 \
        --cellularMode active \
        --cellularBars 4 \
        --batteryState discharging \
        --batteryLevel 100

    # On the clean device, which has none of these, and before the first launch,
    # which is the one that reads them.
    xcrun simctl spawn "$udid" defaults write -g AppleLocale -string "$screenshot_locale"
    xcrun simctl spawn "$udid" defaults write -g AppleLanguages \
        -array "${screenshot_locale//_/-}"

    xcrun simctl ui "$udid" appearance dark

    # Whether the frames that drive the real photo library
    # (`screenshot_library_frames`) have anything to drive it with. The tests
    # skip on 0 and assert on 1, and the repository does not carry
    # `Screenshots/Stamped`. `TEST_RUNNER_` is xcodebuild's own prefix for
    # passing a variable through to the test runner.
    export TEST_RUNNER_OPENHIKES_STAMPED_LIBRARY=0
    [[ "$skip_photos" == false && -d "$photo_dir" ]] || return 0

    local photos=() photo
    for photo in "$photo_dir"/*.[jJ][pP][gG] "$photo_dir"/*.[jJ][pP][eE][gG]; do
        if [[ -f "$photo" ]]; then photos+=("$photo"); fi
    done
    [[ ${#photos[@]} -gt 0 ]] || return 0

    # One call for the whole library: one per photograph is what hung.
    if ! run_with_deadline "$addmedia_timeout_seconds" \
        xcrun simctl addmedia "$udid" "${photos[@]}"; then
        echo "simctl addmedia did not finish within ${addmedia_timeout_seconds}s." >&2
        return 1
    fi
    echo "Added ${#photos[@]} photo(s) to the simulator library."
    export TEST_RUNNER_OPENHIKES_STAMPED_LIBRARY=1
}

# Builds the app and its UI tests once, for every attempt that follows.
build_screenshot_tests() {
    local raw_log="$screenshot_log_dir/build.log"
    echo "[screenshots] building…" >&2
    set +e
    xcodebuild build-for-testing \
        -project "$screenshot_project" \
        -scheme "$screenshot_scheme" \
        -skipPackagePluginValidation \
        -destination "platform=iOS Simulator,id=$udid" \
        -derivedDataPath "$derived_data" 2>&1 \
        | format_xcodebuild_stream "$raw_log" >&2
    local statuses=("${PIPESTATUS[@]}")
    set -e
    if [[ ${statuses[0]} -ne 0 || ${statuses[1]} -ne 0 ]]; then
        echo "[screenshots] the build failed — see $raw_log" >&2
        exit 1
    fi
}

# Installs the app, and grants it the photo library when there is one.
install_app() {
    local app
    app="$(find "$derived_data/Build/Products" -maxdepth 2 -name OpenHikes.app -path '*-iphonesimulator/*' | head -1)"
    [[ -n "$app" ]] || { echo "No OpenHikes.app under $derived_data/Build/Products." >&2; exit 1; }
    xcrun simctl install "$udid" "$app"
    if [[ "$TEST_RUNNER_OPENHIKES_STAMPED_LIBRARY" == 1 ]]; then
        xcrun simctl privacy "$udid" grant photos "$screenshot_bundle_id"
    fi
}

# Grants or takes away location before a group of frames: see
# `screenshot_location_frames`. Granted rather than prompted for, because a
# frame is a picture of the app, and Always rather than While Using, so starting
# a recording does not raise the upgrade prompt either.
#
# **After the install, not before.** A location grant made to a bundle the
# device does not have yet is lost when `xcodebuild` installs it. Granted to the
# installed app it holds, and `test-without-building` installs over it as an
# update, which keeps it.
set_location_access() {
    if [[ "$1" == granted ]]; then
        xcrun simctl privacy "$udid" grant location-always "$screenshot_bundle_id"
    else
        xcrun simctl privacy "$udid" reset location "$screenshot_bundle_id"
        # The last simulated fix too, which a location frame leaves behind.
        xcrun simctl location "$udid" clear >/dev/null 2>&1 || true
    fi
}

# Lifts the frames out of a result bundle into the output directory under their
# own names, and prints the number of each frame it wrote. `xcresulttool export
# attachments` writes them under generated UUID names, with a manifest.json that
# maps each one back to the name the test gave it.
export_screenshot_frames() {
    local result_bundle="$1" staging="$2"
    local passed
    passed="$(xcrun xcresulttool get test-results tests --path "$result_bundle" \
        | swift "$screenshots_lib_dir/screenshot-passed-tests.swift")" || return 0
    [[ -n "$passed" ]] || return 0
    rm -rf "$staging"
    xcrun xcresulttool export attachments \
        --path "$result_bundle" \
        --output-path "$staging" >/dev/null 2>&1 || return 0

    local manifest="$staging/manifest.json"
    [[ -f "$manifest" ]] || return 0

    # `plutil -extract` rather than jq, which is not a dependency of this
    # repository. The outer loop walks *tests*, and its condition asks whether
    # the manifest has an entry at that index, not whether that entry has an
    # attachment: that would stop the walk at the first test that shot nothing.
    local test_index=0 attachment_index exported readable frame identifier
    while /usr/bin/plutil -extract "$test_index" raw -o /dev/null -- "$manifest" 2>/dev/null; do
        identifier="$(/usr/bin/plutil -extract "$test_index.testIdentifier" raw -o - "$manifest" 2>/dev/null || true)"
        if ! printf '%s\n' "$passed" | grep -Fxq -- "$identifier"; then
            test_index=$((test_index + 1))
            continue
        fi
        attachment_index=0
        while exported="$(/usr/bin/plutil -extract "$test_index.attachments.$attachment_index.exportedFileName" raw -o - "$manifest" 2>/dev/null)"; do
            readable="$(/usr/bin/plutil -extract "$test_index.attachments.$attachment_index.suggestedHumanReadableName" raw -o - "$manifest" 2>/dev/null)"
            # "01-trail-and-its-photos_0_<uuid>.png" -> "01-trail-and-its-photos"
            frame="${readable%%_*}"
            if [[ -f "$staging/$exported" && "$frame" =~ ^[0-9][0-9]- ]]; then
                if fit_screenshot_frame "$staging/$exported"; then
                    mv -f "$staging/$exported" "$output_dir/$frame.png"
                    printf '%s\n' "${frame%%-*}"
                fi
            fi
            attachment_index=$((attachment_index + 1))
        done
        test_index=$((test_index + 1))
    done
    rm -rf "$staging"
}

# Brings a frame to a size App Store Connect takes: see
# Scripts/lib/fit-screenshot.swift. Says what it changed on stderr, since stdout
# is the list of frames shot.
fit_screenshot_frame() {
    swift "$screenshots_lib_dir/fit-screenshot.swift" "${screenshot_store_sizes[@]}" -- "$1" >&2 || return 1
    local size accepted
    size="$(/usr/bin/sips -g pixelWidth -g pixelHeight "$1" \
        | awk '$1 ~ /^pixel(Width|Height):$/ { print $2 }' | paste -sd x -)"
    for accepted in "${screenshot_store_sizes[@]}"; do
        if [[ "$size" == "$accepted" ]]; then return 0; fi
    done
    echo "Rejected $(basename "$1"): $size is not an App Store screenshot size." >&2
    return 1
}

# One xcodebuild run over `frames`, exported. Prints the frames it shot.
run_screenshot_group() {
    local attempt="$1"
    shift
    local frames=("$@") only_testing=() frame
    # The runner in the set's language and region too, as the device is.
    local locale_options=(-testLanguage "${screenshot_locale%%_*}" -testRegion "${screenshot_locale##*_}")
    for frame in "${frames[@]}"; do
        only_testing+=("-only-testing:$screenshot_suite/$(screenshot_test_for_frame "$frame")")
    done

    local result_bundle="$screenshot_log_dir/$attempt.xcresult"
    local raw_log="$screenshot_log_dir/$attempt.log"
    rm -rf "$result_bundle"

    echo "[screenshots] $attempt: frames ${frames[*]}" >&2
    # No diagnostics, as Scripts/run-ui-tests.sh collects none: Xcode 27's
    # `simctl diagnose` holds the result bundle for ten minutes before a retry.
    set +e
    xcodebuild test-without-building \
        -project "$screenshot_project" \
        -scheme "$screenshot_scheme" \
        -skipPackagePluginValidation \
        -destination "platform=iOS Simulator,id=$udid" \
        -derivedDataPath "$derived_data" \
        "${locale_options[@]}" \
        -resultBundlePath "$result_bundle" \
        -collect-test-diagnostics never \
        -test-timeouts-enabled YES \
        -default-test-execution-time-allowance "$frame_time_allowance_seconds" \
        -maximum-test-execution-time-allowance "$frame_time_allowance_seconds" \
        "${only_testing[@]}" 2>&1 \
        | format_xcodebuild_stream "$raw_log" >&2
    local statuses=("${PIPESTATUS[@]}")
    set -e

    if [[ ${statuses[0]} -ne 0 || ${statuses[1]} -ne 0 ]]; then
        echo "[screenshots] $attempt failed (xcodebuild ${statuses[0]}, log ${statuses[1]}) — see $raw_log" >&2
        # Exit 65 includes ordinary test failures. Export only frames whose
        # own tests passed, never one attached by a failed or crashed test.
        if [[ ${statuses[0]} -ne 65 || ${statuses[1]} -ne 0 ]]; then return 0; fi
    fi

    [[ -d "$result_bundle" ]] || return 0
    export_screenshot_frames "$result_bundle" "$screenshot_log_dir/attachments-$attempt"
}

# Preserve evidence from five completed runs, including failures. An active
# run has no marker, so another capture cannot prune its bundle mid-export.
finish_screenshot_run() {
    touch "$screenshot_log_dir/.complete"
    local completed=0 directory
    while IFS= read -r directory; do
        [[ -f "$directory/.complete" ]] || continue
        completed=$((completed + 1))
        if (( completed > 5 )); then rm -rf "$directory"; fi
    done < <(find "$screenshot_runs_dir" -mindepth 1 -maxdepth 1 -type d | sort -r)
}

# Shoots `frames` in two groups — without location, then with it — and prints
# the frames that came out.
run_screenshot_attempt() {
    local attempt="$1"
    shift
    local plain=() located=() frame
    for frame in "$@"; do
        if [[ "$screenshot_location_frames" == *" $frame "* ]]; then
            located+=("$frame")
        else
            plain+=("$frame")
        fi
    done
    if [[ ${#plain[@]} -gt 0 ]]; then
        set_location_access reset
        run_screenshot_group "$attempt-plain" "${plain[@]}"
    fi
    if [[ ${#located[@]} -gt 0 ]]; then
        set_location_access granted
        run_screenshot_group "$attempt-location" "${located[@]}"
    fi
}

screenshots_main() {
    device_name="${OPENHIKES_SCREENSHOT_DEVICE:-}"
    screenshot_run_id="$(date -u +%Y%m%dT%H%M%SZ)-$$"
    device_type="${OPENHIKES_SCREENSHOT_DEVICE_TYPE:-iPhone 18 Pro Max}"
    output_root="$repository_root/Screenshots/Output"
    clean_output=false
    export OPENHIKES_SCREENSHOT_DATE="${OPENHIKES_SCREENSHOT_DATE:-$(date -u +%F)}"
    photo_dir="$repository_root/Screenshots/Stamped"
    derived_data="$repository_root/DerivedData/Screenshots"
    keep_device=false
    prepared_device=false
    pool_owner=""
    skip_photos=false
    retry=true
    local requested=()

    while [[ $# -gt 0 ]]; do
        case "$1" in
            --frame) require_value "$1" "${2:-}"; requested+=("$2"); shift 2 ;;
            --output) require_value "$1" "${2:-}"; output_root="$2"; shift 2 ;;
            --clean) clean_output=true; shift ;;
            --photos) require_value "$1" "${2:-}"; photo_dir="$2"; shift 2 ;;
            --device) require_value "$1" "${2:-}"; device_name="$2"; prepared_device=false; shift 2 ;;
            --prepared-device)
                require_value "$1" "${2:-}"
                device_name="$2"
                if ! [[ "$device_name" =~ ^[0-9A-Fa-f]{8}(-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}$ ]]; then
                    echo "--prepared-device needs a pool device’s UDID." >&2
                    exit 2
                fi
                prepared_device=true
                shift 2
                ;;
            --device-type) require_value "$1" "${2:-}"; device_type="$2"; shift 2 ;;
            --pool-owner) require_value "$1" "${2:-}"; pool_owner="$2"; shift 2 ;;
            --derived-data) require_value "$1" "${2:-}"; derived_data="$2"; shift 2 ;;
            --no-photos) skip_photos=true; shift ;;
            --no-retry) retry=false; shift ;;
            --keep) keep_device=true; shift ;;
            -h|--help) usage; exit 0 ;;
            *) echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
        esac
    done

    case "$device_type" in
        'iPhone 18 Pro Max'|"$screenshot_duo_type"|"$screenshot_tablet_type") ;;
        *)
            echo "Unsupported screenshot device type: $device_type" \
                "(iPhone 18 Pro Max, $screenshot_duo_type or $screenshot_tablet_type)." >&2
            exit 2
            ;;
    esac
    device_name="${device_name:-$(screenshot_default_device "$device_type")}"
    # See *The iPhone Duo* and *The iPad* at the top of this file. Before any
    # device is touched, so a machine without hinge skips the set rather than
    # shooting it closed.
    local without_hinge
    if [[ "$device_type" == "$screenshot_duo_type" ]] && ! without_hinge="$(hinge_command)"; then
        echo "[screenshots] skipped, the open iPhone Duo needs hinge: $without_hinge"
        return 0
    fi

    local frames=() frame entry
    if [[ ${#requested[@]} -eq 0 ]]; then
        for entry in "${screenshot_frames[@]}"; do frames+=("${entry%%:*}"); done
    else
        for frame in "${requested[@]}"; do
            # "3" and "03" both mean frame 03.
            if [[ "$frame" =~ ^[0-9]+$ ]]; then frame="$(printf '%02d' "$((10#$frame))")"; fi
            if ! screenshot_test_for_frame "$frame" >/dev/null; then
                echo "Unknown frame: $frame (expected 01-10)" >&2
                exit 2
            fi
            if [[ " ${frames[*]:-} " != *" $frame "* ]]; then frames+=("$frame"); fi
        done
    fi

    udid="$(resolve_simulator_udid "$device_name" 2>/dev/null || true)"
    if [[ "$prepared_device" == true && -z "$udid" ]]; then
        echo "No available prepared iOS simulator with UDID $device_name." >&2
        exit 2
    fi
    if [[ "$prepared_device" == true ]]; then
        OPENHIKES_SIM_POOL_DEVICE_TYPE="$device_type" "$repository_root/Scripts/sim-pool.sh" \
            validate "$udid" ${pool_owner:+--owner "$pool_owner"} || exit 2
    fi
    output_dir="$(screenshot_output_directory "$output_root" "$device_type" "$screenshot_locale")" || exit $?
    device_pinned=false
    if [[ "$device_name" =~ ^[0-9A-Fa-f]{8}(-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}$ ]]; then
        device_pinned=true
    fi

    if ! prepare_screenshot_device; then
        if [[ "$prepared_device" == true ]]; then
            echo "The photo library could not be filled; acquire a clean pool device before retrying." >&2
            exit 1
        fi
        echo "Starting over from a clean device." >&2
        prepare_screenshot_device || { echo "The photo library could not be filled." >&2; exit 1; }
    fi
    # On the clean device, which has just booted closed: Scripts/duo-pose.sh can
    # be relied on for one fold from cold. A pose that did not happen stops the
    # run rather than shooting a set on the wrong display.
    if [[ "$device_type" == "$screenshot_duo_type" ]]; then
        "$repository_root/Scripts/duo-pose.sh" open --device "$udid" --orientation landscape
    fi
    # After the device is clean, since a clean device is a new UDID.
    echo "Simulator: $device_name ($udid)"

    # Without the stamped library the frames that import it would only skip,
    # so they are not run — nor retried as though they had failed.
    local skipped=()
    if [[ "$TEST_RUNNER_OPENHIKES_STAMPED_LIBRARY" == 0 ]]; then
        local kept=()
        for frame in "${frames[@]}"; do
            if [[ "$screenshot_library_frames" == *" $frame "* ]]; then
                skipped+=("$frame")
            else
                kept+=("$frame")
            fi
        done
        frames=(${kept[@]+"${kept[@]}"})
    fi
    if [[ ${#frames[@]} -eq 0 ]]; then
        echo "[screenshots] skipped, no stamped library: ${skipped[*]} — nothing left to shoot."
        return 0
    fi
    if [[ ${#skipped[@]} -gt 0 && "$clean_output" == true ]]; then
        echo "Keeping earlier captures because some requested frames need the stamped library." >&2
        clean_output=false
    fi

    mkdir -p "$derived_data"
    screenshot_runs_dir="$derived_data/ScreenshotRuns"
    screenshot_log_dir="$screenshot_runs_dir/$screenshot_run_id"
    mkdir -p "$screenshot_log_dir"
    trap finish_screenshot_run EXIT
    build_screenshot_tests
    install_app
    screenshot_prepare_output "$output_root" "$output_dir" "$clean_output" "${frames[@]}"
    # Retried once, and only the frames that did not come out: a wait can lose
    # to a busy machine rather than to a bug.
    local shot=() missing=("${frames[@]}") attempt
    for attempt in 1 2; do
        while IFS= read -r frame; do
            if [[ -n "$frame" ]]; then shot+=("$frame"); fi
        done < <(run_screenshot_attempt "$attempt" "${missing[@]}")
        missing=()
        for frame in "${frames[@]}"; do
            if [[ " ${shot[*]:-} " != *" $frame "* ]]; then missing+=("$frame"); fi
        done
        if [[ ${#missing[@]} -eq 0 || "$retry" == false || $attempt -eq 2 ]]; then
            break
        fi
        echo "[screenshots] not shot: ${missing[*]} — retrying those once." >&2
    done

    echo
    echo "[screenshots] $output_dir"
    for frame in "${frames[@]}"; do
        for entry in "$output_dir/$frame"-*.png; do
            [[ -f "$entry" ]] || continue
            local size
            size="$(/usr/bin/sips -g pixelWidth -g pixelHeight "$entry" 2>/dev/null \
                | awk '$1 ~ /^pixel(Width|Height):$/ { printf "%s ", $2 }')"
            printf '  %-44s %s\n' "$(basename "$entry")" "$size"
        done
    done
    echo "Logs and result bundles: $screenshot_log_dir"

    if [[ "$keep_device" == false && "$prepared_device" == false ]]; then
        xcrun simctl shutdown "$udid"
    fi

    if [[ ${#skipped[@]} -gt 0 ]]; then
        echo "[screenshots] skipped, no stamped library: ${skipped[*]}" >&2
    fi
    if [[ ${#missing[@]} -gt 0 ]]; then
        echo "[screenshots] FAILED — not shot: ${missing[*]}" >&2
        return 1
    fi
    echo "[screenshots] ${#shot[@]} of ${#frames[@]} frame(s) shot."
}
