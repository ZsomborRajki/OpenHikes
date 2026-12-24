#!/usr/bin/env bash
#
# Smoke tests for the shell scripts and the Swift tools under Scripts/, which no
# Swift suite can reach. A script joins when a wrong answer from it would be
# quiet: a check that passes about nothing, a run on the wrong simulator, a file
# uploaded over another.
#
# Scripts/check-archive.sh is all that stands between a release and a product
# shipped without one of its languages.
# Scripts/release-version.sh is the TestFlight workflow's one decision: the
# build number App Store Connect will accept, made once per upload, on a runner
# nobody watches.
# They run against fixtures written here rather than against a stub.
#
# The scripts are run for real against recording stubs on PATH (`xcrun`,
# `xcodebuild`, `swiftlint`, `periphery`, `hinge`, `osmium`,
# `pyosmium-up-to-date`, `planetiler`, `gh`, `curl` and more), and against
# fixtures written here. No app is built, no simulator is touched and no file in
# the checkout is changed.
#
# Exit status:
#   0  every case passed
#   1  a case failed

set -euo pipefail

repository_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# Pin fixture paths once; the suite may itself cross UTC midnight.
export OPENHIKES_SCREENSHOT_DATE=2026-10-27
screenshot_test_date="${OPENHIKES_SCREENSHOT_DATE//-/_}"

usage() {
    cat <<'EOF'
Usage: Scripts/run-script-tests.sh [--verbose]

Runs the repository's shell scripts against stubbed
xcrun/xcodebuild/swiftlint/periphery/hinge/osmium/pyosmium-up-to-date and
asserts what they sent where.

Options:
  --verbose       Print each script's own output as it runs
  -h, --help      Show this help
EOF
}

verbose=false
show_help=false
# Every argument, and --help only once the whole line has been checked.
while [[ $# -gt 0 ]]; do
    case "$1" in
        --verbose)
            verbose=true
            shift
            ;;
        -h|--help)
            show_help=true
            shift
            ;;
        *)
            echo "error: unknown option '$1'." >&2
            usage >&2
            exit 2
            ;;
    esac
done

if [[ "$show_help" == true ]]; then
    usage
    exit 0
fi

work="$(mktemp -d -t openhikes-script-tests)"
trap 'rm -rf "$work"' EXIT
stub_bin="$work/bin"
mkdir -p "$stub_bin"

# Answers the handful of simctl subcommands the scripts make, and records every
# call so a test can assert which device each one addressed. STUB_DEVICES names
# the `simctl list devices` fixture; STUB_CONTAINER is what get_app_container
# prints, and an empty one makes it fail the way a missing app does.
# STUB_CREATED_UDID, when set, is what `simctl create` answers, and the device
# it made is appended to the fixture — under its last runtime, so a fixture
# that should grow ends with an iOS one. STUB_CLONED_UDID is the same for
# `simctl clone`, and STUB_CLONED_STATE the state the clone is listed in,
# Shutdown unless a case says otherwise: the fixture does not follow `boot`.
# `delete` and `rename` edit the fixture as the real ones edit
# the machine, though a `rename` fails with STUB_RENAME_FAILS set, a `delete` of
# the device STUB_DELETE_FAILS names, and every `list devices` after the first
# STUB_LISTS_BEFORE_FAILING. `list runtimes` answers from STUB_RUNTIMES and
# `list devicetypes` from STUB_DEVICE_TYPES, and both exit 1 after it with
# STUB_LISTING_FAILS set. The iOS Simulator SDK's version is
# STUB_IOS_SDK_VERSION, and unset there is no such SDK.
export STUB_REAL_SWIFT="$(xcrun --find swift)"
export STUB_REAL_MACOS_SDK="$(xcrun --sdk macosx --show-sdk-path)"
cat > "$stub_bin/xcrun" <<'STUB'
#!/usr/bin/env bash
printf 'xcrun %s\n' "$*" >> "$STUB_CALL_LOG"
if [[ "${1:-} ${2:-}" == "--find swift" ]]; then
    printf '%s\n' "$STUB_REAL_SWIFT"
    exit 0
fi
if [[ "${1:-} ${2:-} ${3:-}" == "--sdk macosx --show-sdk-path" ]]; then
    printf '%s\n' "$STUB_REAL_MACOS_SDK"
    exit 0
fi
if [[ "${1:-} ${2:-} ${3:-}" == "--sdk iphonesimulator --show-sdk-version" ]]; then
    [[ -n "${STUB_IOS_SDK_VERSION:-}" ]] || exit 1
    printf '%s\n' "$STUB_IOS_SDK_VERSION"
    exit 0
fi
if [[ "${1:-}" == "swiftc" ]]; then
    [[ -z "${STUB_SHARED_EXTRACTION_FAIL:-}" ]] || exit 17
    while [[ $# -gt 0 ]]; do
        if [[ "$1" == "-emit-localized-strings-path" ]]; then
            : > "$2/SharedTargetStrings.stringsdata"
            break
        fi
        shift
    done
    exit 0
fi
if [[ -n "${STUB_SCREENSHOT_RESULTS:-}" ]]; then
    case "$*" in
        "xcresulttool get test-results tests"*) cat "$STUB_SCREENSHOT_RESULTS"; exit 0 ;;
        "xcresulttool export attachments"*)
            while [[ $# -gt 0 ]]; do
                if [[ "$1" == --output-path ]]; then
                    mkdir -p "$2"
                    cp "$STUB_SCREENSHOT_ATTACHMENTS"/* "$2/"
                    exit 0
                fi
                shift
            done
            ;;
    esac
fi
# A recording, read back: `xctrace export` and `xcresulttool` answer from the
# fixture files in STUB_TRACE_DIR, the table of contents or whichever table
# the export names. An export of the table STUB_TRACE_EXPORT_FAIL names fails
# instead, as `xctrace` does: a line on standard error and a status.
if [[ -n "${STUB_TRACE_DIR:-}" ]]; then
    if [[ -n "${STUB_TRACE_EXPORT_FAIL:-}" && "$*" == "xctrace export"*"\"$STUB_TRACE_EXPORT_FAIL\""* ]]; then
        echo "Export failed: the stand-in table could not be read" >&2
        exit 3
    fi
    case "$*" in
        "xctrace export"*"--toc"*) cat "$STUB_TRACE_DIR/toc.xml" ;;
        "xctrace export"*'"kdebug"'*) cat "$STUB_TRACE_DIR/kdebug.xml" ;;
        "xctrace export"*'"kdebug-strings"'*) cat "$STUB_TRACE_DIR/kdebug-strings.xml" ;;
        "xctrace export"*'"os-signpost"'*) cat "$STUB_TRACE_DIR/os-signpost.xml" ;;
        "xcresulttool get test-results tests"*) cat "$STUB_TRACE_DIR/tests.json" ;;
        "xcresulttool get test-results activities"*) cat "$STUB_TRACE_DIR/activities.json" ;;
    esac
fi
# `xcstringstool sync <catalog> …` leaves the catalog as it found it, the way a
# sync of one already current does; with STUB_CATALOG_BEHIND set it adds an
# entry the source would have extracted, the way a sync of one that is behind
# does.
if [[ "${1:-}" == "xcstringstool" && "${2:-}" == "sync" && -n "${STUB_CATALOG_BEHIND:-}" ]]; then
    sed -i '' '/^  "strings" : {$/a\
    "A string the catalog lacks" : {\
\
    },
' "$3"
fi
# `devicectl device info displays` answers from STUB_DISPLAYS, the state of an
# iPhone Duo's two displays; unset, it answers nothing, the way a device with
# no display list does.
if [[ "${1:-} ${2:-} ${3:-} ${4:-}" == "devicectl device info displays" && -n "${STUB_DISPLAYS:-}" ]]; then
    cat "$STUB_DISPLAYS"
fi
[[ "${1:-}" == "simctl" ]] || exit 0
shift
# A simulator's log settings for one subsystem are one file in its home, which
# STUB_SIMULATOR_HOME names: `--mode` rewrites what is there and `--reset`
# takes it away, as the real ones do.
if [[ -n "${STUB_SIMULATOR_HOME:-}" ]]; then
    settings="$STUB_SIMULATOR_HOME/Library/Preferences/Logging/Subsystems/com.apple.SwiftUI.plist"
    case "$*" in
        "getenv "*" HOME") printf '%s\n' "$STUB_SIMULATOR_HOME" ;;
        "spawn "*" log config --subsystem com.apple.SwiftUI --mode "*)
            mkdir -p "$(dirname "$settings")"
            printf 'rewritten\n' > "$settings"
            ;;
        "spawn "*" log config --subsystem com.apple.SwiftUI --reset") rm -f "$settings" ;;
    esac
fi
case "${1:-}" in
    list)
        if [[ "${2:-}" == "runtimes" ]]; then
            cat "${STUB_RUNTIMES:-/dev/null}"
            [[ -z "${STUB_LISTING_FAILS:-}" ]] || exit 1
        elif [[ "${2:-}" == "devicetypes" ]]; then
            cat "${STUB_DEVICE_TYPES:-/dev/null}"
            [[ -z "${STUB_LISTING_FAILS:-}" ]] || exit 1
        else
            if [[ -n "${STUB_LISTS_BEFORE_FAILING:-}" ]] \
                && (( $(grep -c 'simctl list devices' "$STUB_CALL_LOG") > STUB_LISTS_BEFORE_FAILING )); then
                exit 1
            fi
            cat "$STUB_DEVICES"
        fi
        ;;
    create)
        if [[ -n "${STUB_CREATED_UDID:-}" ]]; then
            printf '    %s (%s) (Shutdown) \n' "$2" "$STUB_CREATED_UDID" >> "$STUB_DEVICES"
            printf '%s\n' "$STUB_CREATED_UDID"
        fi
        ;;
    clone)
        if [[ -n "${STUB_CLONED_UDID:-}" ]]; then
            printf '    %s (%s) (%s) \n' "$3" "$STUB_CLONED_UDID" "${STUB_CLONED_STATE:-Shutdown}" \
                >> "$STUB_DEVICES"
            printf '%s\n' "$STUB_CLONED_UDID"
        fi
        ;;
    delete)
        [[ "$2" != "${STUB_DELETE_FAILS:-}" ]] || exit 1
        grep -vF "($2)" "$STUB_DEVICES" > "$STUB_DEVICES.next" || true
        mv "$STUB_DEVICES.next" "$STUB_DEVICES"
        ;;
    rename)
        [[ -z "${STUB_RENAME_FAILS:-}" ]] || exit 1
        while IFS= read -r line; do
            if [[ "$line" == *"($2)"* ]]; then
                state="${line##*(}"
                printf '    %s (%s) (%s \n' "$3" "$2" "$state"
            else
                printf '%s\n' "$line"
            fi
        done < "$STUB_DEVICES" > "$STUB_DEVICES.next"
        mv "$STUB_DEVICES.next" "$STUB_DEVICES"
        ;;
    get_app_container)
        if [[ -z "${STUB_CONTAINER:-}" ]]; then
            echo "No such file or directory" >&2
            exit 1
        fi
        printf '%s\n' "$STUB_CONTAINER"
        ;;
    location)
        # The playback form ends in a lone `-` and has its waypoints piped in.
        # Read them: a stub that exits without draining leaves the `printf`
        # upstream to take a SIGPIPE, which `set -o pipefail` would report as
        # simulate-hike.sh having failed.
        if [[ "${!#}" == "-" ]]; then
            cat > /dev/null
        fi
        ;;
esac
STUB

# The real one, unless STUB_NO_RECORDING asks for a machine on which nothing
# matches, so a case that has to get past render-trace.sh's check for another
# recording does, whatever another session is doing.
cat > "$stub_bin/pgrep" <<'STUB'
#!/usr/bin/env bash
[[ -z "${STUB_NO_RECORDING:-}" ]] || exit 1
exec /usr/bin/pgrep "$@"
STUB

# Records every xcodebuild invocation and reports whatever outcome a case asks
# for. STUB_XCODEBUILD_OUTPUT stands in for a run's console output, which
# run-ui-tests.sh reads its failed-test summary out of.
# STUB_XCODEBUILD_SERIAL_OUTPUT takes its place for a pass told not to fan out.
cat > "$stub_bin/xcodebuild" <<'STUB'
#!/usr/bin/env bash
printf 'xcodebuild %s\n' "$*" >> "$STUB_CALL_LOG"
if [[ -n "${STUB_XCODEBUILD_SERIAL_OUTPUT:-}" && "$*" == *"-parallel-testing-enabled NO"* ]]; then
    STUB_XCODEBUILD_OUTPUT="$STUB_XCODEBUILD_SERIAL_OUTPUT"
fi
printf '%s\n' "${STUB_XCODEBUILD_OUTPUT:-Test Suite 'All tests' passed at 2026-08-30 12:00:00.000.}"
if [[ "${1:-}" == test-without-building ]]; then
    if [[ -n "${STUB_SCREENSHOT_RESULTS:-}" ]]; then
        while [[ $# -gt 0 ]]; do
            if [[ "$1" == -resultBundlePath ]]; then mkdir -p "$2"; break; fi
            shift
        done
    fi
    exit "${STUB_XCODEBUILD_TEST_STATUS:-${STUB_XCODEBUILD_STATUS:-0}}"
fi
exit "${STUB_XCODEBUILD_STATUS:-0}"
STUB

# Records every swiftlint invocation. `swiftlint version` answers with
# STUB_SWIFTLINT_VERSION, which most cases set to the pin so the drift warning
# stays out of the output they read. STUB_SWIFTLINT_STATUS and
# STUB_SWIFTLINT_OUTPUT stand in for the lint's own verdict.
cat > "$stub_bin/swiftlint" <<'STUB'
#!/usr/bin/env bash
printf 'swiftlint %s\n' "$*" >> "$STUB_CALL_LOG"
if [[ "${1:-}" == "version" ]]; then
    printf '%s\n' "$STUB_SWIFTLINT_VERSION"
    exit 0
fi
printf '%s' "${STUB_SWIFTLINT_OUTPUT:-}"
exit "${STUB_SWIFTLINT_STATUS:-0}"
STUB

# Records every periphery invocation and reports whatever a case asks for.
# `periphery version` answers with the pin, so the version check passes unless
# a case sets STUB_PERIPHERY_VERSION to something else; STUB_PERIPHERY_OUTPUT
# stands in for what the scan printed, which is the only thing the script reads
# to decide whether .periphery.yml was honoured.
cat > "$stub_bin/periphery" <<'STUB'
#!/usr/bin/env bash
printf 'periphery %s\n' "$*" >> "$STUB_CALL_LOG"
if [[ "${1:-}" == "version" ]]; then
    printf '%s\n' "$STUB_PERIPHERY_VERSION"
    exit 0
fi
printf '%s' "${STUB_PERIPHERY_OUTPUT:-* No unused code detected.}"
exit "${STUB_PERIPHERY_STATUS:-0}"
STUB

# Records every hinge invocation. With STUB_HINGE_ANGLE_FAILS set, a `set` that
# waits for the angle fails the way hinge's does when the angle never arrives,
# and one sent unconfirmed (`-t 0`) still goes out, as hinge's does. A machine
# without hinge is OPENHIKES_HINGE naming a path where there is none.
cat > "$stub_bin/hinge" <<'STUB'
#!/usr/bin/env bash
printf 'hinge %s\n' "$*" >> "$STUB_CALL_LOG"
for degrees; do :; done
if [[ " $* " == *" set "* && " $* " != *" -t 0 "* && -n "${STUB_HINGE_ANGLE_FAILS:-}" ]]; then
    echo "hinge_helper: the hinge angle did not reach $degrees.0 within 1.0 s" >&2
    exit 1
fi
STUB

# Answers the four gh subcommands Scripts/cancel-branch-runs.sh makes, and
# records every one. STUB_GH_DEFAULT_BRANCH is what `gh repo view` reports.
# STUB_GH_RUNS names a file of the TSV rows `gh run list` prints for the branch
# it was asked about, completed runs included, because deciding which of them
# is still worth cancelling is the script's job and not the API's.
# STUB_GH_CONFLICT, STUB_GH_CANCEL_REFUSES and STUB_GH_COMPLETED each name run
# ids. A cancel of the first is answered in the words gh 2.103.3 prints for the
# API's 409, which carry no status code; of the second, as a token with no
# Actions scope is. `gh run view` reports the third `completed` and every other
# run still in progress.
cat > "$stub_bin/gh" <<'STUB'
#!/usr/bin/env bash
printf 'gh %s\n' "$*" >> "$STUB_CALL_LOG"
case "${1:-} ${2:-}" in
    "repo view")
        printf '%s\n' "${STUB_GH_DEFAULT_BRANCH:-main}"
        ;;
    "run list")
        [[ -z "${STUB_GH_RUNS:-}" ]] || cat "$STUB_GH_RUNS"
        ;;
    "run cancel")
        id="${3:-}"
        if [[ " ${STUB_GH_CONFLICT:-} " == *" $id "* ]]; then
            echo "Cannot cancel a workflow run that is completed" >&2
            exit 1
        fi
        if [[ " ${STUB_GH_CANCEL_REFUSES:-} " == *" $id "* ]]; then
            echo "HTTP 403: Resource not accessible by integration" >&2
            exit 1
        fi
        echo "Request to cancel workflow $id submitted."
        ;;
    "run view")
        id="${3:-}"
        if [[ " ${STUB_GH_COMPLETED:-} " == *" $id "* ]]; then
            echo "completed"
        else
            echo "in_progress"
        fi
        ;;
    *)
        echo "stub gh: no answer for '$*'" >&2
        exit 64
        ;;
esac
STUB

# Answers the osmium commands Scripts/trail-cells.sh makes, and the
# `merge` Scripts/vector-extras.sh makes besides, and records each. It reads no
# extract: `tags-filter`, `add-locations-to-ways` and `merge` write an empty
# file where `-o` or `--output` says. `cat` writes the OPL fixture STUB_OSMIUM_RELATIONS,
# STUB_OSMIUM_NODES or STUB_OSMIUM_WAYS names, whichever `-t` asks for, to the
# file `-o` names — and writes the ways without their nodes' positions unless
# the format asks for them, which is what the real one does and is the option
# the script must not lose. STUB_OSMIUM_NO_POSITIONS leaves them out even then.
# `add-locations-to-ways -o -` writes the ways to standard output as `cat`
# writes them to a file, once for each band build-routing streams, and exits
# 1 for the band STUB_OSMIUM_FAIL_BAND names. `extract` writes an empty file
# for each output its `--config` names, into its `--directory`. `fileinfo`
# prints STUB_OSMIUM_TIMESTAMP.
cat > "$stub_bin/osmium" <<'STUB'
#!/usr/bin/env bash
printf 'osmium %s\n' "$*" >> "$STUB_CALL_LOG"
command="${1:-}"
[[ $# -eq 0 ]] || shift
arguments=("$@")
output="" kind="" format="" config="" directory=""
for (( index = 0; index < ${#arguments[@]}; index++ )); do
    case "${arguments[index]}" in
        -o) output="${arguments[index + 1]:-}" ;;
        --output=*) output="${arguments[index]#--output=}" ;;
        -t) kind="${arguments[index + 1]:-}" ;;
        -f) format="${arguments[index + 1]:-}" ;;
        --config) config="${arguments[index + 1]:-}" ;;
        --directory) directory="${arguments[index + 1]:-}" ;;
    esac
done
case "$command" in
    add-locations-to-ways)
        if [[ "$output" == - ]]; then
            [[ "$(basename "${arguments[0]}" .osm.pbf)" != "${STUB_OSMIUM_FAIL_BAND:-}" ]] || exit 1
            if [[ "$format" == *locations_on_ways=true* ]]; then
                cat "$STUB_OSMIUM_WAYS"
            else
                sed -E 's/x[0-9.-]*y[0-9.-]*//g' "$STUB_OSMIUM_WAYS"
            fi
        else
            : > "$output"
        fi
        ;;
    tags-filter|merge)
        : > "$output"
        ;;
    extract)
        for name in $(grep -o '"output":"[^"]*"' "$config" | cut -d '"' -f 4); do
            : > "$directory/$name"
        done
        ;;
    cat)
        if [[ "$kind" == relation ]]; then
            cp "$STUB_OSMIUM_RELATIONS" "$output"
        elif [[ "$kind" == node ]]; then
            cp "$STUB_OSMIUM_NODES" "$output"
        elif [[ "$format" == *locations_on_ways=true* && -z "${STUB_OSMIUM_NO_POSITIONS:-}" ]]; then
            cp "$STUB_OSMIUM_WAYS" "$output"
        else
            sed -E 's/x[0-9.-]*y[0-9.-]*//g' "$STUB_OSMIUM_WAYS" > "$output"
        fi
        ;;
    fileinfo)
        printf '%s\n' "${STUB_OSMIUM_TIMESTAMP:-}"
        ;;
    *)
        echo "stub osmium: no answer for '$command $*'" >&2
        exit 64
        ;;
esac
STUB

# Answers Scripts/trail-cells.sh's update-planet as pyosmium-up-to-date would,
# and records each call. It changes no file. STUB_PYOSMIUM_STATUSES lists what
# each pass exits with, in turn, and its last one repeats: 1 is some changes
# applied and more waiting, 0 is current, and anything else a failure.
cat > "$stub_bin/pyosmium-up-to-date" <<'STUB'
#!/usr/bin/env bash
printf 'pyosmium-up-to-date %s\n' "$*" >> "$STUB_CALL_LOG"
read -r -a statuses <<< "${STUB_PYOSMIUM_STATUSES:-0}"
pass="$(grep -c '^pyosmium-up-to-date ' "$STUB_CALL_LOG")"
(( pass <= ${#statuses[@]} )) || pass=${#statuses[@]}
exit "${statuses[pass - 1]}"
STUB

chmod +x "$stub_bin"/*

# Two booted devices, so `simctl booted` would have to guess, plus a shutdown
# device sharing a name with a booted one across runtimes and a watchOS device
# whose own name contains parentheses.
cat > "$work/devices-two-booted.txt" <<'EOF'
== Devices ==
-- iOS 18.6 --
    iPhone 17 Pro (44444444-4444-4444-4444-444444444444) (Shutdown) 
-- iOS 26.5 --
    iPhone 17 (11111111-1111-1111-1111-111111111111) (Booted) 
    iPhone 17 Pro (22222222-2222-2222-2222-222222222222) (Booted) 
-- watchOS 26.5 --
    Apple Watch Series 11 (46mm) (33333333-3333-3333-3333-333333333333) (Shutdown) 
EOF

cat > "$work/devices-duplicate-name.txt" <<'EOF'
== Devices ==
-- iOS 26.5 --
    iPhone 17 Pro (22222222-2222-2222-2222-222222222222) (Booted) 
    iPhone 17 Pro (55555555-5555-5555-5555-555555555555) (Booted) 
EOF

pro_udid="22222222-2222-2222-2222-222222222222"
plain_udid="11111111-1111-1111-1111-111111111111"

failures=0
current=""

# Runs a script with the stubs in front of PATH. Sets `output` (stdout and
# stderr together), `calls` (what the stubs recorded) and `status`.
run_script() {
    current="$1"
    shift
    export STUB_CALL_LOG="$work/calls.log"
    : > "$STUB_CALL_LOG"
    status=0
    # A PATH of the stubs plus the system directories only: xcbeautify is
    # deliberately out of reach, so the output is the same on a machine that has
    # it. SIGPIPE is ignored, as in every step a GitHub runner starts (a .NET
    # process ignores it, and a child keeps that across exec), so a script that
    # hangs there once a reader leaves a pipe early hangs here too.
    output="$(trap '' PIPE; PATH="$stub_bin:/usr/bin:/bin:/usr/sbin:/sbin" "$@" 2>&1)" || status=$?
    calls="$(cat "$STUB_CALL_LOG")"
    if [[ "$verbose" == true ]]; then
        printf '\n--- %s ---\n%s\n' "$current" "$output"
    fi
}

fail() {
    echo "  FAIL  $current: $1" >&2
    [[ -z "${2:-}" ]] || printf '%s\n' "$2" | sed 's/^/          /' >&2
    failures=$(( failures + 1 ))
}

pass() {
    echo "  ok    $current"
}

expect_status() {
    local expected="$1"
    if [[ "$status" != "$expected" ]]; then
        fail "exited $status, expected $expected" "$output"
        return 1
    fi
}

expect_contains() {
    local haystack="$1" needle="$2" what="$3"
    if [[ "$haystack" != *"$needle"* ]]; then
        fail "$what does not contain '$needle'" "$haystack"
        return 1
    fi
}

expect_absent() {
    local haystack="$1" needle="$2" what="$3"
    if [[ "$haystack" == *"$needle"* ]]; then
        fail "$what still contains '$needle'" "$haystack"
        return 1
    fi
}

ui_tests="$repository_root/Scripts/run-ui-tests.sh"
ui_bundle="OpenHikesUITests"
# One of the tests run-ui-tests.sh pins to its serial pass: the cases below use
# it for the selection checks and for the second pass.
pinned_test="RecordingUITests/testDiscardingARecordingLeavesTheSheetChromeWhereItWas"
recording_test="${pinned_test#*/}"

# A real run claims the simulator it resolved, so the claims go into the work
# directory and never meet a developer's own runs.
device_lock_dir="$work/device-locks"
export OPENHIKES_UI_TEST_LOCK_DIR="$device_lock_dir"
pro_lock="$device_lock_dir/$pro_udid.lock"
# The same for simulator templates: their settled markers and lock, and the
# device directories whose asset tables Scripts/lib/simulator-templates.sh
# reads to decide that a template has settled.
export OPENHIKES_SIM_TEMPLATE_DIR="$work/sim-templates"
export OPENHIKES_SIM_DEVICES_DIR="$work/sim-devices"
export OPENHIKES_SIM_POOL_DIR="$work/sim-pool"
# A template with nothing to download counts as settled at once, rather than
# after the minute of quiet a real one is given.
export OPENHIKES_SIM_TEMPLATE_IDLE_SECONDS=0
cat > "$work/runtimes.json" <<'EOF'
{"runtimes":[{"identifier":"com.apple.CoreSimulator.SimRuntime.iOS-27-0"},{"identifier":"com.apple.CoreSimulator.SimRuntime.watchOS-27-0"}]}
EOF
export STUB_RUNTIMES="$work/runtimes.json"
# The device types the scripts name, with the identifier simctl gives each. An
# iPad's is not its name with dashes, and the 16 GB iPad's name begins with the
# other's, so a lookup has to match the whole name.
cat > "$work/device-types.json" <<'EOF'
{"devicetypes":[{"name":"iPhone 18 Pro","identifier":"com.apple.CoreSimulator.SimDeviceType.iPhone-18-Pro"},{"name":"iPhone 18 Pro Max","identifier":"com.apple.CoreSimulator.SimDeviceType.iPhone-18-Pro-Max"},{"name":"iPhone Duo","identifier":"com.apple.CoreSimulator.SimDeviceType.iPhone-Duo"},{"name":"iPad Pro 13-inch (M5) (16GB)","identifier":"com.apple.CoreSimulator.SimDeviceType.iPad-Pro-13-inch-M5-16GB"},{"name":"iPad Pro 13-inch (M5)","identifier":"com.apple.CoreSimulator.SimDeviceType.iPad-Pro-13-inch-M5-12GB"}]}
EOF
export STUB_DEVICE_TYPES="$work/device-types.json"

# Writes the table `mobileassetd` keeps of its download jobs under way, with
# that many jobs in it, for the device with this UDID.
asset_jobs_table() {
    local directory="$OPENHIKES_SIM_DEVICES_DIR/$1/data/private/var/MobileAsset/AssetsV2/persisted/AutoSetActiveJobDescriptors"
    local entries="" job
    for (( job = 0; job < $2; job++ )); do entries+="<string>job $job</string>"; done
    mkdir -p "$directory"
    printf '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0"><dict><key>SUCorePersistedStatePolicyFields</key><dict><key>currentEntries</key><array>%s</array></dict></dict></plist>\n' \
        "$entries" > "$directory/AutoSetActiveJobDescriptors_TableOfContents.state"
}

echo "Simulator resolution"

export STUB_DEVICES="$work/devices-two-booted.txt"
unset STUB_CONTAINER STUB_XCODEBUILD_STATUS || true

run_script "run-ui-tests --dry-run targets the named device by UDID" \
    "$ui_tests" --device "iPhone 17 Pro" --dry-run
if expect_status 0 \
    && expect_contains "$output" "id=$pro_udid" "the xcodebuild destination" \
    && expect_absent "$output" "name=iPhone" "the xcodebuild destination"; then
    pass
fi

run_script "run-ui-tests resolves the other booted device to its own UDID" \
    "$ui_tests" --device "iPhone 17" --dry-run
if expect_status 0 && expect_contains "$output" "id=$plain_udid" "the xcodebuild destination"; then
    pass
fi

run_script "run-ui-tests sends xcodebuild and simctl to the same device" \
    "$ui_tests" --device "iPhone 17 Pro"
if expect_status 0 \
    && expect_contains "$calls" "id=$pro_udid" "the xcodebuild call" \
    && expect_contains "$calls" "xcrun simctl location $pro_udid clear" "the recorded calls" \
    && expect_absent "$calls" "booted" "the recorded calls"; then
    pass
fi

run_script "run-ui-tests rejects a device name no simulator has" \
    "$ui_tests" --device "iPhone 42 Pro" --dry-run
if expect_status 2 && expect_contains "$output" "No available iOS simulator named" "the error"; then
    pass
fi

STUB_DEVICES="$work/devices-duplicate-name.txt" \
    run_script "run-ui-tests refuses to guess between two devices of one name" \
        "$ui_tests" --device "iPhone 17 Pro" --dry-run
if expect_status 2 && expect_contains "$output" "More than one" "the error"; then
    pass
fi

cat > "$work/devices-two-runtimes.txt" <<'EOF'
== Devices ==
-- iOS 27.0 --
    iPhone 18 Pro (66666666-6666-6666-6666-666666666666) (Shutdown)
-- iOS 27.2 --
    iPhone 18 Pro (77777777-7777-7777-7777-777777777777) (Shutdown)
EOF

# The CI unit-test and accessibility jobs name their device before they boot or
# build anything, with sdk_simulator_udid: the device of that name on the
# runtime of the Xcode's own SDK, whichever newer runtimes the image adds, with
# or without a namesake.
simulator_lib="$repository_root/Scripts/lib/simulator.sh"

STUB_DEVICES="$work/devices-two-runtimes.txt" STUB_IOS_SDK_VERSION="27.0" \
    run_script "sdk_simulator_udid picks the device on the SDK's runtime, not the newest" \
        bash -c 'source "$1"; sdk_simulator_udid "$2"' _ "$simulator_lib" "iPhone 18 Pro"
if expect_status 0 && [[ "$output" == "66666666-6666-6666-6666-666666666666" ]]; then
    pass
elif [[ "$status" == 0 ]]; then
    fail "printed something other than the iOS 27.0 device's UDID" "$output"
fi

STUB_DEVICES="$work/devices-two-runtimes.txt" STUB_IOS_SDK_VERSION="27.1" \
    run_script "sdk_simulator_udid refuses a name the SDK's runtime has no device of" \
        bash -c 'source "$1"; sdk_simulator_udid "$2"' _ "$simulator_lib" "iPhone 18 Pro"
if expect_status 1 \
    && expect_contains "$output" "No available iOS 27.1 simulator named 'iPhone 18 Pro'" "the error" \
    && expect_contains "$output" "-- iOS 27.2 --" "the device list"; then
    pass
fi

STUB_DEVICES="$work/devices-two-runtimes.txt" \
    run_script "sdk_simulator_udid fails when the Xcode has no iOS Simulator SDK" \
        bash -c 'source "$1"; sdk_simulator_udid "$2"' _ "$simulator_lib" "iPhone 18 Pro"
if expect_status 1 && expect_contains "$output" "no iOS Simulator SDK" "the error"; then
    pass
fi

echo "Result bundle handling"

# --dry-run only prints, so it must leave the bundle at --result-bundle alone. A
# real run clears a stale one, because xcodebuild refuses to write over it.
sentinel_bundle="$work/sentinel.xcresult"
make_sentinel_bundle() {
    rm -rf "$sentinel_bundle"
    mkdir -p "$sentinel_bundle"
    printf 'sentinel\n' > "$sentinel_bundle/Info.plist"
}

make_sentinel_bundle
run_script "run-ui-tests --dry-run leaves the result bundle in place" \
    "$ui_tests" --device "iPhone 17 Pro" --dry-run --result-bundle "$sentinel_bundle"
if expect_status 0 \
    && expect_contains "$output" "-resultBundlePath" "the printed invocation" \
    && expect_absent "$calls" "xcodebuild" "the recorded calls"; then
    if [[ -f "$sentinel_bundle/Info.plist" ]]; then
        pass
    else
        fail "--dry-run deleted $sentinel_bundle"
    fi
fi

make_sentinel_bundle
run_script "run-ui-tests clears a stale result bundle on a real run" \
    "$ui_tests" --device "iPhone 17 Pro" --result-bundle "$sentinel_bundle"
if expect_status 0 \
    && expect_contains "$calls" "-resultBundlePath $sentinel_bundle" "the xcodebuild call"; then
    if [[ -e "$sentinel_bundle" ]]; then
        fail "the stale bundle at $sentinel_bundle was not removed"
    else
        pass
    fi
fi

# The fan-out reaches xcodebuild for a bare --all and only there: anything
# narrower has nothing to spread, and CI, which always passes --suite, must stay
# serial. A parallel --all runs twice, the classes across clones and then the
# pinned tests, so the dry run has to print both. The end-of-run sysdiagnose
# hangs to its 600s timeout on Xcode 27, so both of them, and the --suite shape
# CI runs, have to skip it.
run_script "run-ui-tests --all prints the parallel pass and the pinned second one" \
    "$ui_tests" --device "iPhone 17 Pro" --all --dry-run
printed_invocations="$(printf '%s\n' "$output" | grep -c -- "-retry-tests-on-failure" || true)"
printed_diagnostics="$(printf '%s\n' "$output" | grep -c -- "-collect-test-diagnostics never" || true)"
if expect_status 0 \
    && expect_contains "$output" "-parallel-testing-enabled YES" "the printed invocation" \
    && expect_contains "$output" "-parallel-testing-worker-count 4" "the printed invocation" \
    && expect_contains "$output" "Workers: 4 simulator clones" "the printed summary" \
    && expect_contains "$output" "-only-testing:$ui_bundle/$pinned_test" "the second invocation" \
    && expect_contains "$output" "-skip-testing:$ui_bundle/$pinned_test" "the first invocation"; then
    if [[ "$printed_invocations" != 2 ]]; then
        fail "printed $printed_invocations invocations, expected 2" "$output"
    elif [[ "$printed_diagnostics" != 2 ]]; then
        fail "printed -collect-test-diagnostics never $printed_diagnostics times, expected 2" "$output"
    else
        pass
    fi
fi

# `accessibility-ui-tests` runs `--suite <class> --all`.
run_script "run-ui-tests keeps a single class serial and skips test diagnostics, as CI runs it" \
    "$ui_tests" --device "iPhone 17 Pro" --suite AccessibilityUITests --all --retry --dry-run
if expect_status 0 \
    && expect_contains "$output" "-collect-test-diagnostics never" "the printed invocation" \
    && expect_absent "$output" "-parallel-testing-enabled" "the printed invocation"; then
    pass
fi

run_script "run-ui-tests keeps a single test serial" \
    "$ui_tests" --device "iPhone 17 Pro" --test testTheWeatherBadgeOpensTheWholeReading --dry-run
if expect_status 0 \
    && expect_absent "$output" "-parallel-testing-enabled" "the printed invocation"; then
    pass
fi

run_script "run-ui-tests --parallel overrides the default count" \
    "$ui_tests" --device "iPhone 17 Pro" --all --parallel 5 --dry-run
if expect_status 0 \
    && expect_contains "$output" "-parallel-testing-worker-count 5" "the printed invocation"; then
    pass
fi

# The count is optional: a parser that took the next argument regardless would
# read `--parallel --all` as a worker count of "--all".
run_script "run-ui-tests --parallel does not swallow the flag after it" \
    "$ui_tests" --device "iPhone 17 Pro" --parallel --all --dry-run
if expect_status 0 \
    && expect_contains "$output" "-parallel-testing-worker-count 4" "the printed invocation" \
    && expect_contains "$output" "RecordingUITests" "the selected tests"; then
    pass
fi

# xcodebuild spreads classes, never the methods in one, so an explicit
# --parallel here would boot clones that sit idle.
run_script "run-ui-tests refuses --parallel for a single test" \
    "$ui_tests" --device "iPhone 17 Pro" --parallel --dry-run
if expect_status 2 \
    && expect_contains "$output" "needs --all without --suite" "the error" \
    && expect_absent "$calls" "xcodebuild" "the recorded calls"; then
    pass
fi

run_script "run-ui-tests refuses --parallel for a single class" \
    "$ui_tests" --device "iPhone 17 Pro" --suite SettingsUITests --all --parallel --dry-run
if expect_status 2 \
    && expect_contains "$output" "needs --all without --suite" "the error"; then
    pass
fi

run_script "run-ui-tests refuses --serial and --parallel together" \
    "$ui_tests" --device "iPhone 17 Pro" --all --serial --parallel 3 --dry-run
if expect_status 2 \
    && expect_contains "$output" "contradict each other" "the error"; then
    pass
fi

run_script "run-ui-tests rejects a worker count that cannot parallelise" \
    "$ui_tests" --device "iPhone 17 Pro" --all --parallel 1 --dry-run
if expect_status 2 \
    && expect_contains "$output" "worker count of 2 or more" "the error"; then
    pass
fi

run_script "run-ui-tests rejects a worker count that is not a number" \
    "$ui_tests" --device "iPhone 17 Pro" --all --parallel two --dry-run
if expect_status 2 \
    && expect_contains "$output" "worker count of 2 or more" "the error"; then
    pass
fi

echo "Derived data"

# The pinned serial pass is a second xcodebuild, and has to build in the same
# place as the first.
run_script "run-ui-tests --derived-data reaches both passes" \
    "$ui_tests" --device "iPhone 17 Pro" --all --derived-data "$work/dd" --dry-run
if expect_status 0 \
    && expect_contains "$output" "-derivedDataPath $work/dd" "the printed invocation" \
    && expect_contains "$output" "Derived data: $work/dd" "the printed summary"; then
    if [[ "$(grep -c -- "-derivedDataPath" <<< "$output")" == 2 ]]; then
        pass
    else
        fail "only one of the two passes was given -derivedDataPath" "$output"
    fi
fi

# xcodebuild refuses to write over an existing bundle, so the pinned pass writes
# a sibling of the one named.
run_script "run-ui-tests --result-bundle reaches both passes" \
    "$ui_tests" --device "iPhone 17 Pro" --all --result-bundle "$work/run.xcresult" --dry-run
if expect_status 0 \
    && expect_contains "$output" "-resultBundlePath $work/run.xcresult" "the printed invocation" \
    && expect_contains "$output" "Pinned pass result bundle: $work/run-serial.xcresult" "the printed summary"; then
    if [[ "$(grep -c -- "-resultBundlePath" <<< "$output")" != 2 ]]; then
        fail "only one of the two passes was given -resultBundlePath" "$output"
    elif ! tail -n 1 <<< "$output" | grep -qF -- "-resultBundlePath $work/run-serial.xcresult"; then
        fail "the pinned pass does not name the sibling bundle" "$output"
    else
        pass
    fi
fi

# Through the environment as well as the flag, as OPENHIKES_SIMULATOR_NAME is.
run_script "run-ui-tests takes the derived-data path from the environment" \
    env OPENHIKES_DERIVED_DATA="$work/dd-env" \
    "$ui_tests" --device "iPhone 17 Pro" --dry-run
if expect_status 0 \
    && expect_contains "$output" "-derivedDataPath $work/dd-env" "the printed invocation"; then
    pass
fi

run_script "run-ui-tests leaves derived data alone when nobody asked" \
    "$ui_tests" --device "iPhone 17 Pro" --dry-run
if expect_status 0 \
    && expect_absent "$output" "-derivedDataPath" "the printed invocation" \
    && expect_absent "$output" "Derived data:" "the printed summary"; then
    pass
fi

echo "Products already built"

# CI builds once and tests in other jobs, from the products alone. Such a run
# must not need the project, or it would resolve the packages and could build.
built_products="$work/Products/OpenHikes.xctestrun"
mkdir -p "$work/Products"
: > "$built_products"
export STUB_XCODEBUILD_OUTPUT="Test Case '-[OpenHikesUITests.AccessibilityUITests testMap]' passed (12.0 seconds)."
run_script "run-ui-tests --xctestrun tests the products and builds nothing" \
    "$ui_tests" --device "iPhone 17 Pro" --suite AccessibilityUITests --all --retry \
    --xctestrun "$built_products" --result-bundle "$work/built.xcresult"
if expect_status 0 \
    && expect_contains "$calls" "xcodebuild test-without-building -xctestrun $built_products -destination platform=iOS Simulator,id=$pro_udid" "the invocation" \
    && expect_contains "$calls" "-only-testing:$ui_bundle/AccessibilityUITests" "the invocation" \
    && expect_contains "$calls" "-retry-tests-on-failure -test-iterations 2" "the invocation" \
    && expect_contains "$calls" "-resultBundlePath $work/built.xcresult" "the invocation" \
    && expect_contains "$calls" "-parallel-testing-enabled NO" "the invocation" \
    && expect_absent "$calls" "-project" "the invocation" \
    && expect_absent "$calls" "-scheme" "the invocation"; then
    pass
fi

run_script "run-ui-tests --xctestrun reaches both passes of a parallel --all" \
    "$ui_tests" --device "iPhone 17 Pro" --all --xctestrun "$built_products" --dry-run
if expect_status 0; then
    fanned_pass="$(grep -- "-parallel-testing-enabled YES" <<< "$output" || true)"
    pinned_pass="$(tail -n 1 <<< "$output")"
    if expect_contains "$fanned_pass" "test-without-building -xctestrun $built_products" "the first pass" \
        && expect_absent "$fanned_pass" "-parallel-testing-enabled NO" "the first pass" \
        && expect_contains "$pinned_pass" "test-without-building -xctestrun $built_products" "the pinned pass" \
        && expect_contains "$pinned_pass" "-only-testing:$ui_bundle/$pinned_test" "the pinned pass" \
        && expect_contains "$pinned_pass" "-parallel-testing-enabled NO" "the pinned pass"; then
        pass
    fi
fi

# xcodebuild ignores a name the products lack and passes, so what ran is read
# from its output.
for mode in "" --verbose; do
    export STUB_XCODEBUILD_OUTPUT="Test Suite 'Selected tests' passed at 2026-08-30 12:00:00.000."
    # shellcheck disable=SC2086
    run_script "run-ui-tests --xctestrun fails when nothing ran${mode:+, $mode}" \
        "$ui_tests" --device "iPhone 17 Pro" --suite AccessibilityUITests --all --xctestrun "$built_products" $mode
    if expect_status 1 \
        && expect_contains "$output" "No test ran for these" "the error" \
        && expect_contains "$output" "  AccessibilityUITests" "the error" \
        && expect_absent "$output" "UI tests passed." "the verdict"; then
        pass
    fi

    export STUB_XCODEBUILD_OUTPUT="Test Case '-[OpenHikesUITests.AccessibilityUITests testMap]' passed (12.0 seconds)."
    # shellcheck disable=SC2086
    run_script "run-ui-tests --xctestrun passes when the class ran${mode:+, $mode}" \
        "$ui_tests" --device "iPhone 17 Pro" --suite AccessibilityUITests --all --xctestrun "$built_products" $mode
    if expect_status 0 && expect_contains "$output" "UI tests passed." "the verdict"; then
        pass
    fi
done

export STUB_XCODEBUILD_OUTPUT="Test Case '-[OpenHikesUITests.${pinned_test%%/*} ${pinned_test#*/}]' skipped (0.1 seconds).
Test Case '-[OpenHikesUITests.${pinned_test%%/*} ${pinned_test#*/}Too]' passed (12.0 seconds)."
run_script "run-ui-tests --xctestrun takes neither a skipped test nor its neighbour for the one asked for" \
    "$ui_tests" --device "iPhone 17 Pro" --suite "${pinned_test%%/*}" --test "${pinned_test#*/}" --xctestrun "$built_products"
if expect_status 1 && expect_contains "$output" "  $pinned_test" "the error"; then
    pass
fi

# A parallel pass and the pinned one after it, each with lines of its own.
fanned_lines=""
while IFS= read -r name; do
    fanned_lines+="Test case '$name.testOne()' passed on 'Clone 1 of X' (12.0 seconds)"$'\n'
done < <("$ui_tests" --list | sed 's|/.*||' | sort -u)
pinned_lines=""
while IFS= read -r name; do
    pinned_lines+="Test Case '-[OpenHikesUITests.${name/\// }]' passed (12.0 seconds)."$'\n'
done < <("$ui_tests" --help | sed -n 's/^Pinned now: //p' | tr ' ' '\n')
export STUB_XCODEBUILD_OUTPUT="$fanned_lines" STUB_XCODEBUILD_SERIAL_OUTPUT="$pinned_lines"
run_script "run-ui-tests --xctestrun passes when every class and pinned test ran" \
    "$ui_tests" --device "iPhone 17 Pro" --all --xctestrun "$built_products"
if expect_status 0 && expect_contains "$output" "UI tests passed." "the verdict"; then
    pass
fi

STUB_XCODEBUILD_OUTPUT="$(grep -v "'WalkUITests\." <<< "$fanned_lines")"
run_script "run-ui-tests --xctestrun names the one class that did not run" \
    "$ui_tests" --device "iPhone 17 Pro" --all --xctestrun "$built_products"
if expect_status 1 \
    && expect_contains "$output" "  WalkUITests" "the error" \
    && expect_absent "$output" "  RecordingUITests" "the error" \
    && expect_contains "$output" "Pinned to one simulator" "the output"; then
    pass
fi

export STUB_XCODEBUILD_OUTPUT="$fanned_lines"
STUB_XCODEBUILD_SERIAL_OUTPUT="$(grep -v "${pinned_test#*/}\]" <<< "$pinned_lines")"
run_script "run-ui-tests --xctestrun names the pinned test that did not run" \
    "$ui_tests" --device "iPhone 17 Pro" --all --xctestrun "$built_products"
if expect_status 1 \
    && expect_contains "$output" "  $pinned_test" "the error" \
    && expect_absent "$output" "  WalkUITests" "the error"; then
    pass
fi
unset STUB_XCODEBUILD_OUTPUT STUB_XCODEBUILD_SERIAL_OUTPUT

run_script "run-ui-tests refuses an .xctestrun that is not there" \
    "$ui_tests" --device "iPhone 17 Pro" --xctestrun "$work/Products/none.xctestrun"
if expect_status 2 \
    && expect_contains "$output" "No .xctestrun file at" "the error" \
    && expect_absent "$calls" "xcodebuild" "the calls"; then
    pass
fi

run_script "run-ui-tests builds what it tests when nobody says otherwise" \
    "$ui_tests" --device "iPhone 17 Pro" --suite AccessibilityUITests --all --dry-run
if expect_status 0 \
    && expect_contains "$output" "xcodebuild test -project" "the printed invocation" \
    && expect_contains "$output" "-scheme OpenHikesUI" "the printed invocation" \
    && expect_absent "$output" "-xctestrun" "the printed invocation" \
    && expect_absent "$output" "-enableCodeCoverage" "the printed invocation"; then
    pass
fi

echo "Device locking"

# The claim is given back, so the next run is not refused by a ghost.
rm -rf "$device_lock_dir"
run_script "run-ui-tests releases the device it claimed" \
    "$ui_tests" --device "iPhone 17 Pro"
if expect_status 0 && expect_contains "$calls" "xcodebuild" "the recorded calls"; then
    if [[ -e "$pro_lock" ]]; then
        fail "the claim at $pro_lock outlived the run"
    else
        pass
    fi
fi

# A second run against a device somebody already has is refused. The holder is
# this suite's own PID, which is alive by definition.
rm -rf "$device_lock_dir"
mkdir -p "$pro_lock"
printf '%s\n' "$$" > "$pro_lock/pid"
run_script "run-ui-tests refuses a simulator another run holds" \
    "$ui_tests" --device "iPhone 17 Pro"
if expect_status 2 \
    && expect_contains "$output" "pid $$" "the refusal" \
    && expect_absent "$calls" "xcodebuild" "the recorded calls"; then
    pass
fi

# A claim left behind by a run that is gone is no claim. The dead PID is a real
# one, reaped: a made-up number can be a process this machine is running.
rm -rf "$device_lock_dir"
mkdir -p "$pro_lock"
( exit 0 ) &
dead_pid=$!
wait "$dead_pid" 2>/dev/null || true
printf '%s\n' "$dead_pid" > "$pro_lock/pid"
run_script "run-ui-tests takes over a claim whose run is gone" \
    "$ui_tests" --device "iPhone 17 Pro"
if expect_status 0 && expect_contains "$calls" "xcodebuild" "the recorded calls"; then
    pass
fi

# Two runs started together, the second looking between the first one's `mkdir`
# and the PID it writes next. `mkdir` is a stub that starts the second run
# there and waits for it, so the window is as wide as that run.
cat > "$stub_bin/mkdir" <<'STUB'
#!/usr/bin/env bash
/bin/mkdir "$@" || exit
if [[ -n "${STUB_SECOND_RUN:-}" && "${!#}" == "$STUB_SECOND_RUN_AT" ]]; then
    second_run="$STUB_SECOND_RUN"
    unset STUB_SECOND_RUN
    STUB_CALL_LOG="$STUB_SECOND_RUN_LOG.calls" "$second_run" --device "iPhone 17 Pro" \
        > "$STUB_SECOND_RUN_LOG" 2>&1
    printf 'exited %s\n' "$?" >> "$STUB_SECOND_RUN_LOG"
fi
exit 0
STUB
chmod +x "$stub_bin/mkdir"
rm -rf "$device_lock_dir"
second_run_log="$work/second-run.log"
: > "$second_run_log.calls"
STUB_SECOND_RUN="$ui_tests" STUB_SECOND_RUN_AT="$pro_lock" STUB_SECOND_RUN_LOG="$second_run_log" \
    run_script "run-ui-tests leaves a claim alone whose run has not written its PID yet" \
    "$ui_tests" --device "iPhone 17 Pro"
rm -f "$stub_bin/mkdir"
if expect_status 0 \
    && expect_contains "$calls" "xcodebuild" "the first run's calls" \
    && expect_absent "$(cat "$second_run_log.calls")" "xcodebuild" "the second run's calls" \
    && expect_contains "$(cat "$second_run_log")" "exited 2" "the second run" \
    && expect_contains "$(cat "$second_run_log")" "delete $pro_lock" "the second run's refusal"; then
    if [[ -e "$pro_lock" ]]; then
        fail "the claim at $pro_lock outlived the run"
    else
        pass
    fi
fi

# The escape hatch runs, and leaves the other run's claim where it found it.
rm -rf "$device_lock_dir"
mkdir -p "$pro_lock"
printf '%s\n' "$$" > "$pro_lock/pid"
run_script "run-ui-tests --no-device-lock starts without taking the claim" \
    "$ui_tests" --device "iPhone 17 Pro" --no-device-lock
if expect_status 0 && expect_contains "$calls" "xcodebuild" "the recorded calls"; then
    if [[ -f "$pro_lock/pid" ]]; then
        pass
    else
        fail "--no-device-lock released a claim it never took"
    fi
fi

# --dry-run claims nothing: it must not take a device from a real run.
rm -rf "$device_lock_dir"
run_script "run-ui-tests --dry-run claims no device" \
    "$ui_tests" --device "iPhone 17 Pro" --dry-run
if expect_status 0; then
    if [[ -e "$pro_lock" ]]; then
        fail "--dry-run left a claim at $pro_lock"
    else
        pass
    fi
fi

echo "Test outcome summary"

# What a run failed is named at the end of it. The fixture has a test that
# passed, one that failed both attempts, and one that passed on the retry. The
# retried one carries the spelling a *parallel* run prints, `Test case
# 'Class.method()' … on 'Clone N of …'`, copied from a real run: a serial run
# prints `Test Case '-[Bundle.Class method]'` and never the other, so a summary
# has to read both.
export STUB_XCODEBUILD_OUTPUT="Test Case '-[OpenHikesUITests.RecordingUITests testGreen]' passed (12.0 seconds).
Test Case '-[OpenHikesUITests.CommunityUITests testBroken]' failed (3.0 seconds).
Test Case '-[OpenHikesUITests.CommunityUITests testBroken]' failed (3.1 seconds).
Test case 'WalkUITests.testFlaky()' failed on 'Clone 1 of iPhone 17 Pro - OpenHikesUITests-Runner (1234)' (9.0 seconds).
Test case 'WalkUITests.testFlaky()' passed on 'Clone 2 of iPhone 17 Pro - OpenHikesUITests-Runner (1235)' (4.0 seconds)."
export STUB_XCODEBUILD_STATUS=65

rm -rf "$device_lock_dir"
run_script "run-ui-tests names what a red run failed, apart from what passed on a retry" \
    "$ui_tests" --device "iPhone 17 Pro"
if expect_status 65 \
    && expect_contains "$output" "Failed:" "the summary" \
    && expect_contains "$output" "CommunityUITests/testBroken" "the failed list" \
    && expect_absent "$output" "RecordingUITests/testGreen" "the summary" \
    && expect_contains "$output" "Passed on a retry:" "the summary" \
    && expect_contains "$output" "WalkUITests/testFlaky" "the retried list"; then
    pass
fi

# The retried ones are named on a green run too, because -retry-tests-on-failure
# makes them look like tests that always pass. Nothing failed here.
export STUB_XCODEBUILD_OUTPUT="Test Case '-[OpenHikesUITests.RecordingUITests testGreen]' passed (12.0 seconds).
Test case 'WalkUITests.testFlaky()' failed on 'Clone 1 of iPhone 17 Pro - OpenHikesUITests-Runner (1234)' (9.0 seconds).
Test case 'WalkUITests.testFlaky()' passed on 'Clone 2 of iPhone 17 Pro - OpenHikesUITests-Runner (1235)' (4.0 seconds)."
export STUB_XCODEBUILD_STATUS=0

rm -rf "$device_lock_dir"
run_script "run-ui-tests names a retry a green run absorbed" \
    "$ui_tests" --device "iPhone 17 Pro"
if expect_status 0 \
    && expect_contains "$output" "Passed on a retry:" "the summary" \
    && expect_contains "$output" "WalkUITests/testFlaky" "the retried list" \
    && expect_absent "$output" "Failed:" "the summary"; then
    pass
fi

unset STUB_XCODEBUILD_OUTPUT STUB_XCODEBUILD_STATUS

# An ordinary run prints neither heading.
rm -rf "$device_lock_dir"
run_script "run-ui-tests stays quiet when there is nothing to report" \
    "$ui_tests" --device "iPhone 17 Pro"
if expect_status 0 \
    && expect_absent "$output" "Failed:" "the summary" \
    && expect_absent "$output" "Passed on a retry:" "the summary"; then
    pass
fi

echo "Raw log handling"

# Drives Scripts/lib/xcodebuild-output.sh the way the test scripts do, as the
# last element of a pipeline under `set +e`, and prints both halves of
# PIPESTATUS. The upstream half exits with the status the case asks for,
# standing in for xcodebuild.
cat > "$work/format-stream.sh" <<'CASE'
#!/usr/bin/env bash
set -uo pipefail
# shellcheck source=/dev/null
source "$1/Scripts/lib/xcodebuild-output.sh"
raw_log="$2"
upstream_status="${3:-0}"
set +e
{
    echo "Building for testing..."
    echo "note: a line neither the formatter nor the fallback filter prints"
    exit "$upstream_status"
} | format_xcodebuild_stream "$raw_log"
statuses=("${PIPESTATUS[@]}")
printf 'upstream=%s log=%s\n' "${statuses[0]}" "${statuses[1]}"
CASE
chmod +x "$work/format-stream.sh"

# A directory that does not exist rather than one chmod'd unwritable, so that
# tee fails the same way when this suite is run as root.
missing_log="$work/no-such-directory/xcodebuild.log"
written_log="$work/written.log"

run_script "format_xcodebuild_stream reports a raw log it could not write" \
    "$work/format-stream.sh" "$repository_root" "$missing_log"
if expect_status 0 \
    && expect_contains "$output" "could not write the raw xcodebuild log to $missing_log" "the error" \
    && expect_contains "$output" "log=1" "the reported statuses"; then
    pass
fi

# The point of reading the two halves separately: a failed write must not be
# read as a failed run, and a failed run must not be read as a failed write.
run_script "format_xcodebuild_stream keeps xcodebuild's status while reporting the write" \
    "$work/format-stream.sh" "$repository_root" "$missing_log" 65
if expect_status 0 && expect_contains "$output" "upstream=65 log=1" "the reported statuses"; then
    pass
fi

# The fallback filter matches none of these lines and exits 1 for it, which
# still has to pass as a written log.
rm -f "$written_log"
run_script "format_xcodebuild_stream tolerates a filter that matched nothing" \
    "$work/format-stream.sh" "$repository_root" "$written_log"
if expect_status 0 \
    && expect_contains "$output" "log=0" "the reported statuses" \
    && expect_absent "$output" "could not write" "the output"; then
    if [[ -s "$written_log" ]] && grep -q "neither the formatter nor the fallback filter" "$written_log"; then
        pass
    else
        fail "the raw log at $written_log did not get the unformatted line"
    fi
fi

echo "Coverage floor gate"

# What is asserted is the decision made about a report: which target it
# measured, what it publishes, and when it says no.
coverage_gate="$repository_root/Scripts/check-coverage-floor.sh"
gate_work="$work/gates"
mkdir -p "$gate_work"

# One target at a stated coverage, in the shape `xccov --report --json` writes.
write_coverage() {
    local path="$1" name="$2" fraction="$3" covered="$4" executable="$5"
    printf '{"targets":[{"name":"%s","lineCoverage":%s,"coveredLines":%s,"executableLines":%s}]}\n' \
        "$name" "$fraction" "$covered" "$executable" > "$path"
}

run_coverage() {
    local description="$1" report="$2" floor="${3:-55.0}"
    run_script "$description" env \
        COVERAGE_TARGET=OpenHikes.app \
        COVERAGE_FLOOR="$floor" \
        COVERAGE_SELECTION=OpenHikesTests \
        "$coverage_gate" "$report"
}

write_coverage "$gate_work/above.json" OpenHikes.app 0.5742 5742 10000
run_coverage "check-coverage-floor publishes what it measured over which selection" \
    "$gate_work/above.json"
if expect_status 0 \
    && expect_contains "$output" \
        '`OpenHikes.app` line coverage **57.42%**, at or above the 55.00% floor (5742/10000 lines), measured over `OpenHikesTests`.' \
        "the published line"; then
    pass
fi

# The floor is a floor. Equal to it is not under it.
write_coverage "$gate_work/exact.json" OpenHikes.app 0.55 110 200
run_coverage "check-coverage-floor passes coverage exactly at the floor" \
    "$gate_work/exact.json"
if expect_status 0 && expect_contains "$output" "at or above" "the published line"; then
    pass
fi

# The measured number is printed beside the failure, not instead of it.
write_coverage "$gate_work/under.json" OpenHikes.app 0.4999 100 200
run_coverage "check-coverage-floor fails under the floor and still says what it measured" \
    "$gate_work/under.json"
if expect_status 1 \
    && expect_contains "$output" "below the 55.00% floor" "the published line" \
    && expect_contains "$output" "::error::Coverage fell to 49.99%" "the annotation" \
    && expect_contains "$output" ".github/workflows/ci.yml" "the annotation"; then
    pass
fi

# A report with no such target is not zero coverage — it is a report about
# something else, and the names it did carry are what say which.
write_coverage "$gate_work/renamed.json" OpenHikesShared 0.9 90 100
run_coverage "check-coverage-floor does not read a renamed target as a fall" \
    "$gate_work/renamed.json"
if expect_status 1 \
    && expect_contains "$output" "saw OpenHikesShared" "the annotation" \
    && expect_absent "$output" "line coverage **" "the output"; then
    pass
fi

printf '{"targets":[]}\n' > "$gate_work/uninstrumented.json"
run_coverage "check-coverage-floor says it saw nothing on an uninstrumented build" \
    "$gate_work/uninstrumented.json"
if expect_status 1 && expect_contains "$output" "saw nothing" "the annotation"; then
    pass
fi

# Only when there is a job summary to write to.
current="check-coverage-floor writes its line to the job summary"
summary_file="$gate_work/summary.md"
: > "$summary_file"
status=0
output="$(PATH="$stub_bin:/usr/bin:/bin:/usr/sbin:/sbin" env \
    COVERAGE_TARGET=OpenHikes.app COVERAGE_FLOOR=55.0 COVERAGE_SELECTION=OpenHikesTests \
    GITHUB_STEP_SUMMARY="$summary_file" \
    "$coverage_gate" "$gate_work/above.json" 2>&1)" || status=$?
if expect_status 0 \
    && expect_contains "$(cat "$summary_file")" "line coverage **57.42%**" "the job summary"; then
    pass
fi

# Four files at numbers that put the two answers far apart: with the views the
# whole target is at 45%, and without them at 83%.
cat > "$gate_work/files.json" <<'FIXTURE'
{"targets":[{"name":"OpenHikes.app","lineCoverage":0.4545,"coveredLines":500,"executableLines":1100,"files":[
  {"name":"SettingsView.swift","path":"/Users/runner/work/OpenHikes/OpenHikes/Settings/SettingsView.swift","coveredLines":0,"executableLines":400},
  {"name":"HikeRow.swift","path":"/Users/runner/work/OpenHikes/OpenHikes/Hikes/HikeRow.swift","coveredLines":0,"executableLines":100},
  {"name":"HikeRecorder.swift","path":"/Users/runner/work/OpenHikes/OpenHikes/Recording/HikeRecorder.swift","coveredLines":400,"executableLines":500},
  {"name":"TileStore.swift","path":"/Users/runner/work/OpenHikes/OpenHikes/Tiles/TileStore.swift","coveredLines":100,"executableLines":100}]}]}
FIXTURE

run_coverage_excluding() {
    local description="$1" report="$2" list="$3" floor="${4:-80.0}"
    run_script "$description" env \
        COVERAGE_TARGET=OpenHikes.app \
        COVERAGE_FLOOR="$floor" \
        COVERAGE_SELECTION=OpenHikesTests \
        COVERAGE_EXCLUSIONS="$list" \
        "$coverage_gate" "$report"
}

# Blank lines and comments are stripped, because the list argues its entries.
cat > "$gate_work/exclusions.txt" <<'FIXTURE'
# The screens only the UI suite evaluates.

OpenHikes/Settings/SettingsView.swift

OpenHikes/Hikes/HikeRow.swift
FIXTURE

run_coverage_excluding "check-coverage-floor measures what is left after the exclusions" \
    "$gate_work/files.json" "$gate_work/exclusions.txt"
if expect_status 0 \
    && expect_contains "$output" \
        'line coverage **83.33%**, at or above the 80.00% floor (500/600 lines)' \
        "the gated number" \
    && expect_contains "$output" \
        'Excludes 2 view files and the 500 lines in them; the whole target reads **45.45%** (500/1100).' \
        "the whole-target figure"; then
    pass
fi

# The floor is about the filtered number.
run_coverage_excluding "check-coverage-floor still fails on a fall in what it does measure" \
    "$gate_work/files.json" "$gate_work/exclusions.txt" 90.0
if expect_status 1 \
    && expect_contains "$output" "::error::Coverage fell to 83.33%" "the annotation"; then
    pass
fi

# A path naming no file is the list rotting into an exemption nobody granted.
cat > "$gate_work/stale.txt" <<'FIXTURE'
OpenHikes/Settings/SettingsView.swift
OpenHikes/Settings/SettingsScreen.swift
FIXTURE
run_coverage_excluding "check-coverage-floor refuses an exclusion that matches nothing" \
    "$gate_work/files.json" "$gate_work/stale.txt"
if expect_status 1 \
    && expect_contains "$output" "OpenHikes/Settings/SettingsScreen.swift" "the annotation" \
    && expect_absent "$output" "OpenHikes/Settings/SettingsView.swift" "the annotation"; then
    pass
fi

# Without the per-file breakdown a report cannot be filtered, and measuring it
# whole would be a pass at the wrong number.
run_coverage_excluding "check-coverage-floor refuses to filter a report with no files" \
    "$gate_work/above.json" "$gate_work/exclusions.txt"
if expect_status 1 && expect_contains "$output" "no per-file breakdown" "the annotation"; then
    pass
fi

run_coverage_excluding "check-coverage-floor says so when the exclusion list is missing" \
    "$gate_work/files.json" "$gate_work/never-written.txt"
if expect_status 2 && expect_contains "$output" "No exclusion list at" "the annotation"; then
    pass
fi

run_coverage "check-coverage-floor measures the whole target when nothing is excluded" \
    "$gate_work/files.json" 45.0
if expect_status 0 \
    && expect_contains "$output" "line coverage **45.45%**" "the published line" \
    && expect_absent "$output" "Excludes" "the published line"; then
    pass
fi

echo "Sanitized selection gate"

# `xcodebuild` drops an `-only-testing:` identifier that resolves to nothing
# without a warning and still exits 0, so this gate counts what the result
# bundle says ran, and fails in both directions.
selection_gate="$repository_root/Scripts/check-sanitized-selection.sh"

# Two suites and three tests, nested under a plan and a bundle the way
# `xcresulttool get test-results tests` nests them.
cat > "$gate_work/nested.json" <<'FIXTURE'
{"testNodes":[{"nodeType":"Test Plan","name":"OpenHikes","children":[
  {"nodeType":"Unit test bundle","name":"OpenHikesTests.xctest","children":[
    {"nodeType":"Test Suite","name":"TileCacheTests","children":[
      {"nodeType":"Test Case","name":"testTrimKeepsClaimedTiles()"},
      {"nodeType":"Test Case","name":"testTrimRemovesOrphans()"}]},
    {"nodeType":"Test Suite","name":"HikeStoreTests","children":[
      {"nodeType":"Test Case","name":"testSaveIsAtomic()"}]}]}]}]}
FIXTURE

# Two suites in different bundles are allowed to share a name, and counting
# them as one would hide exactly the disappearance this gate is for.
cat > "$gate_work/shared-name.json" <<'FIXTURE'
{"testNodes":[
  {"nodeType":"Unit test bundle","name":"OpenHikesTests.xctest","children":[
    {"nodeType":"Test Suite","name":"StoreTests","children":[
      {"nodeType":"Test Case","name":"testSaves()"}]}]},
  {"nodeType":"Unit test bundle","name":"OpenWidgetTests.xctest","children":[
    {"nodeType":"Test Suite","name":"StoreTests","children":[
      {"nodeType":"Test Case","name":"testReads()"}]}]}]}
FIXTURE

run_selection() {
    local description="$1" results="$2" suites="$3" floor="$4"
    run_script "$description" env \
        EXPECTED_SUITES="$suites" TEST_FLOOR="$floor" \
        "$selection_gate" "$results"
}

run_selection "check-sanitized-selection counts suites and tests wherever they nest" \
    "$gate_work/nested.json" 2 3
if expect_status 0 \
    && expect_contains "$output" "**3 tests**" "the published line" \
    && expect_contains "$output" "**2 suites**" "the published line"; then
    pass
fi

run_selection "check-sanitized-selection counts two suites sharing a name as two" \
    "$gate_work/shared-name.json" 2 2
if expect_status 0 \
    && expect_contains "$output" "**2 suites**" "the published line" \
    && expect_contains "$output" "OpenHikesTests.xctest/StoreTests" "the listed suites" \
    && expect_contains "$output" "OpenWidgetTests.xctest/StoreTests" "the listed suites"; then
    pass
fi

# A fall means an identifier stopped matching and its suite was skipped
# without a word.
run_selection "check-sanitized-selection fails a suite that stopped resolving" \
    "$gate_work/nested.json" 3 3
if expect_status 1 && expect_contains "$output" "fell to 2" "the annotation"; then
    pass
fi

# A rise means the list grew and the pin did not, and the next fall would be
# measured against a stale number.
run_selection "check-sanitized-selection fails a suite added without the pin" \
    "$gate_work/nested.json" 1 3
if expect_status 1 && expect_contains "$output" "rose to 2" "the annotation"; then
    pass
fi

# Tests are a floor: a suite gaining one must not turn the build red.
run_selection "check-sanitized-selection lets the test count rise above its floor" \
    "$gate_work/nested.json" 2 2
if expect_status 0; then
    pass
fi

run_selection "check-sanitized-selection fails a suite emptied out under a name that resolves" \
    "$gate_work/nested.json" 2 9
if expect_status 1 && expect_contains "$output" "Only 3 tests ran" "the annotation"; then
    pass
fi

# Both are reported when both are wrong.
printf '{"testNodes":[]}\n' > "$gate_work/nothing-ran.json"
run_selection "check-sanitized-selection reports both pins when a run broke both" \
    "$gate_work/nothing-ran.json" 2 3
if expect_status 1 \
    && expect_contains "$output" "fell to 0" "the annotation" \
    && expect_contains "$output" "Only 0 tests ran" "the annotation"; then
    pass
fi

echo "Resolved pins gate"

# The package suites run against the packages' own lockfiles, so they speak for
# the app only while those pin what the app's pins. These cases hold the gate
# to naming a pin that moved, and to letting the app pin more than a package.
pins_gate="$repository_root/Scripts/check-resolved-pins.sh"
pins_work="$work/resolved-pins"
mkdir -p "$pins_work"

# A lockfile with one pin per `identity version revision` argument.
write_resolved() {
    local file="$1" separator="" identity version revision
    shift
    {
        printf '{\n  "pins" : [\n'
        for pin in "$@"; do
            read -r identity version revision <<< "$pin"
            printf '%s    { "identity" : "%s", "kind" : "remoteSourceControl",' "$separator" "$identity"
            printf ' "location" : "https://github.com/apple/%s.git",' "$identity"
            printf ' "state" : { "revision" : "%s", "version" : "%s" } }\n' "$revision" "$version"
            separator=","
        done
        printf '  ],\n  "version" : 3\n}\n'
    } > "$file"
}

write_resolved "$pins_work/app.resolved" \
    "swift-algorithms 1.2.1 87e50f483c54e6efd60e885f7f5aa946cee68023" \
    "swift-collections 1.7.6 88754449ab766a739610b660e117762115fabc9c" \
    "swift-numerics 1.1.1 0c0290ff6b24942dadb83a929ffaaa1481df04a2" \
    "swiftlintplugins 0.65.1 ef7d692fc6706e8f5628e26bcafaefa445c58a97"
write_resolved "$pins_work/data.resolved" \
    "swift-algorithms 1.2.1 87e50f483c54e6efd60e885f7f5aa946cee68023" \
    "swift-collections 1.7.6 88754449ab766a739610b660e117762115fabc9c"
write_resolved "$pins_work/shared.resolved" \
    "swift-numerics 1.1.1 0c0290ff6b24942dadb83a929ffaaa1481df04a2"

run_script "check-resolved-pins passes packages whose pins the app pins too" \
    "$pins_gate" "$pins_work/app.resolved" "$pins_work/data.resolved" "$pins_work/shared.resolved"
if expect_status 0; then
    pass
fi

# The drift the gate is for: the app moved on and a package did not.
write_resolved "$pins_work/stale.resolved" \
    "swift-algorithms 1.2.1 87e50f483c54e6efd60e885f7f5aa946cee68023" \
    "swift-collections 1.7.6 0000000000000000000000000000000000000000"
run_script "check-resolved-pins names a package pinned at a revision the app is not" \
    "$pins_gate" "$pins_work/app.resolved" "$pins_work/stale.resolved" "$pins_work/shared.resolved"
if expect_status 1 \
    && expect_contains "$output" "swift-collections" "the annotation" \
    && expect_absent "$output" "swift-algorithms" "the annotation"; then
    pass
fi

write_resolved "$pins_work/older.resolved" \
    "swift-numerics 1.1.0 0c0290ff6b24942dadb83a929ffaaa1481df04a2"
run_script "check-resolved-pins names a package pinned at a version the app is not" \
    "$pins_gate" "$pins_work/app.resolved" "$pins_work/older.resolved"
if expect_status 1 && expect_contains "$output" "swift-numerics 1.1.0" "the annotation"; then
    pass
fi

write_resolved "$pins_work/extra.resolved" \
    "swift-system 1.4.0 61e4ca4b81b9e09e2ec863b00c340eb13497dac6"
run_script "check-resolved-pins names a package pin the app does not have" \
    "$pins_gate" "$pins_work/app.resolved" "$pins_work/extra.resolved"
if expect_status 1 && expect_contains "$output" "swift-system" "the annotation"; then
    pass
fi

run_script "check-resolved-pins refuses a lockfile it cannot read" \
    "$pins_gate" "$pins_work/app.resolved" "$pins_work/missing.resolved"
if expect_status 2 && expect_contains "$output" "missing.resolved" "the error"; then
    pass
fi

run_script "check-resolved-pins holds the repository's own lockfiles together" \
    "$pins_gate"
if expect_status 0; then
    pass
fi

echo "CI change filter"

# A job skipped on `false` reports success, so every path nobody thought about
# has to start everything.
changed_code="$repository_root/Scripts/ci-changed-code.sh"
filter_work="$work/change-filter"
mkdir -p "$filter_work"
all_jobs="quality debug-build unit-tests accessibility-ui-tests release-build archive thread-sanitizer"

run_filter() {
    local description="$1" paths="$2"
    printf '%s' "$paths" > "$filter_work/paths.txt"
    : > "$filter_work/summary.md"
    run_script "$description" env GITHUB_STEP_SUMMARY="$filter_work/summary.md" \
        "$changed_code" < "$filter_work/paths.txt"
}

# Takes the jobs that have to start, and holds every other one to `false`.
expect_jobs() {
    local expected=" $* " job answer
    for job in $all_jobs; do
        answer=false
        [[ "$expected" != *" $job "* ]] || answer=true
        if ! grep -qxF -- "$job=$answer" <<< "$output"; then
            fail "$job is not $answer" "$output"
            return 1
        fi
    done
}

run_filter "ci-changed-code starts nothing for prose and the published site" \
    $'README.md\ndocs/x.html\nLICENSE\n'
if expect_status 0 && expect_jobs \
    && expect_contains "$(cat "$filter_work/summary.md")" "\`archive\`" "the job summary"; then
    pass
fi

run_filter "ci-changed-code starts everything for one app file among prose, and names it" \
    $'README.md\nOpenHikes/App/OpenHikesApp.swift\ndocs/x.html\n'
if expect_status 0 && expect_jobs $all_jobs \
    && expect_contains "$output" "OpenHikes/App/OpenHikesApp.swift: quality" "the log" \
    && expect_absent "$output" "README.md:" "the log" \
    && [[ ! -s "$filter_work/summary.md" ]]; then
    pass
fi

# Each of these alone, because one that was wrongly spared would hide behind
# another that was not.
while IFS= read -r unspared; do
    run_filter "ci-changed-code starts everything for $unspared" "$unspared"
    if expect_status 0 && expect_jobs $all_jobs; then
        pass
    fi
done <<'PATHS'
docs.swift
docsite/a.swift
LICENSE.swift
README.md.orig
a-path/nobody.thought-about
.github/workflows/ci.yml
.github/workflows/a-new-one.yml
.github/actions/verify-xcode/action.yml
.swiftlint.yml
OpenHikes.xctestplan
OpenHikes.xcodeproj/project.pbxproj
OpenHikes.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved
OpenHikesData/Package.swift
OpenHikesShared/Package.resolved
OpenHikesShared/Sources/OpenHikesShared/A.swift
OpenHikesTestsSupport/A.swift
OpenWidget/A.swift
Scripts/ci-changed-code.sh
Scripts/a-new-script.sh
Scripts/lib/args.sh
Scripts/lib/simulator.sh
Scripts/lib/vector-extras.yml
PATHS

# What each path that is spared something starts, whole.
while IFS='|' read -r spared expected; do
    run_filter "ci-changed-code starts only what $spared can affect" "$spared"
    # shellcheck disable=SC2086
    if expect_status 0 && expect_jobs $expected; then
        pass
    fi
done <<'PATHS'
OpenHikesShared/Tests/OpenHikesSharedTests/A.swift|quality
OpenHikesData/Tests/OpenHikesDataTests/A.swift|quality
OpenHikesTests/Tiles/A.swift|quality debug-build unit-tests thread-sanitizer
OpenWidgetTests/A.swift|quality debug-build unit-tests
OpenHikesUITests/A.swift|quality debug-build accessibility-ui-tests
OpenHikesWatch/A.swift|quality debug-build unit-tests release-build archive
OpenHikesWatchWidgets/A.swift|quality debug-build unit-tests release-build archive
Scripts/check-coverage-floor.sh|quality debug-build unit-tests
Scripts/run-ui-tests.sh|quality debug-build accessibility-ui-tests
Scripts/sync-string-catalogs.sh|quality debug-build
Scripts/check-string-extraction.sh|quality debug-build
Scripts/string-extraction-exclusions.json|quality debug-build
Scripts/check-archive.sh|quality archive
Scripts/sanitized-sources.sh|quality thread-sanitizer
.github/workflows/testflight.yml|quality archive
.github/workflows/codeql.yml|quality
Scripts/run-script-tests.sh|quality
Scripts/lib/offline-countries/Tool.swift|quality
PATHS

run_filter "ci-changed-code adds up what several files start" \
    $'Scripts/check-archive.sh\nREADME.md\nOpenHikesUITests/A.swift'
if expect_status 0 && expect_jobs quality debug-build accessibility-ui-tests archive; then
    pass
fi

# An answer with no files in it is a fetch that went wrong.
run_filter "ci-changed-code starts everything when no file is listed" $'\n'
if expect_status 0 && expect_jobs $all_jobs \
    && expect_contains "$output" "No changed files reported" "the warning"; then
    pass
fi

# GitHub stops listing there, so what it left out is unknown.
run_filter "ci-changed-code starts everything for a list that may have been cut short" \
    "$(yes README.md | head -n 3000)"
if expect_status 0 && expect_jobs $all_jobs \
    && expect_contains "$output" "GitHub lists no more than 3000" "the warning"; then
    pass
fi

run_script "ci-changed-code --everything starts every job without a list" \
    "$changed_code" --everything < /dev/null
if expect_status 0 && expect_jobs $all_jobs \
    && expect_absent "$output" "No changed files" "the output"; then
    pass
fi

# The filter against the workflow and the tests it speaks for, so that neither
# can move away from it: every job has an answer, every script a job runs
# starts that job, with whatever that script runs, sources or reads in turn,
# and so does every file under Scripts that a hosted test reads. Each line is
# `<job>|<path>`.
workflow="$repository_root/.github/workflows/ci.yml"
wanted="$(
    awk '
        /^jobs:/ { jobs = 1; next }
        jobs && /^  [a-z][a-z-]*:$/ { job = $1; sub(/:/, "", job); next }
        job == "" || job == "changes" || /^ *#/ { next }
        {
            line = $0
            while (match(line, /(Scripts|\.github)\/[A-Za-z0-9_\/.-]+/)) {
                print job "|" substr(line, RSTART, RLENGTH)
                line = substr(line, RSTART + RLENGTH)
            }
        }
    ' "$workflow"
)"
# What a script calls is read as the names of other files under Scripts in it,
# outside its comments, which can only find a call too many. `quality` starts
# for them all, and its own script is this one, which names every other.
hosted_reads="$(grep -rlE '"Scripts[/"]' "$repository_root/OpenHikesTests" "$repository_root/OpenWidgetTests" \
    | tr '\n' '\0' | xargs -0 cat)"
script_files="$(cd "$repository_root" && find Scripts -type f ! -name '.*' | sort)"
# A hosted test can build a path a piece at a time, so one that names the folder
# reads every file there whose name is in it.
while IFS= read -r file; do
    ! grep -qF -- "${file##*/}" <<< "$hosted_reads" || wanted+=$'\n'"unit-tests|$file"
done <<< "$script_files"
wanted="$(grep -v '^quality|' <<< "$wanted" | sort -u)"
unread="$wanted"
while [[ -n "$unread" ]]; do
    called=""
    while IFS='|' read -r job path; do
        [[ "$path" =~ ^Scripts/.*\.(sh|swift)$ ]] || continue
        text="$(grep -vE '^[[:space:]]*(#|//)' "$repository_root/$path" || true)"
        while IFS= read -r file; do
            [[ "$file" == "$path" || "$text" != *"${file##*/}"* ]] || called+="$job|$file"$'\n'
        done <<< "$script_files"
    done <<< "$unread"
    unread="$(sort -u <<< "$called" | sed '/^$/d' | grep -vxF -- "$wanted" || true)"
    [[ -z "$unread" ]] || wanted+=$'\n'"$unread"
done
current="ci-changed-code starts a job for every script it runs, whatever that calls, and every file its tests read"
unanswered=""
while IFS='|' read -r job path; do
    answers="$(printf '%s\n' "$path" | "$changed_code" 2> /dev/null)"
    grep -qxF -- "$job=true" <<< "$answers" || unanswered+="$job is not started by $path"$'\n'
done < <(sort -u <<< "$wanted")
[[ "$verbose" == false ]] || printf '%s\n' "$wanted"
if [[ "$(sort -u <<< "$wanted" | wc -l)" -lt 10 ]]; then
    fail "found hardly any script in the workflow" "$wanted"
elif [[ -n "$unanswered" ]]; then
    fail "a job can be skipped by a change to what it runs" "$unanswered"
else
    pass
fi

current="ci-changed-code answers for every job of the workflow"
workflow_jobs="$(awk '/^jobs:/ { jobs = 1; next } jobs && /^  [a-z][a-z-]*:$/ { sub(/:/, "", $1); print $1 }' "$workflow" \
    | grep -vx changes | sort)"
answered_jobs="$("$changed_code" --everything | sed 's/=.*//' | sort)"
unread_jobs=""
for job in $workflow_jobs; do
    grep -qF -- "if: needs.changes.outputs.$job == 'true'" "$workflow" \
        && grep -qF -- "$job: \${{ steps.filter.outputs.$job }}" "$workflow" \
        || unread_jobs+=" $job"
done
if [[ "$workflow_jobs" != "$answered_jobs" ]]; then
    fail "the workflow's jobs and the answers differ" "$(diff <(echo "$workflow_jobs") <(echo "$answered_jobs") || true)"
elif [[ -n "$unread_jobs" ]]; then
    fail "the workflow does not read the answer for$unread_jobs"
else
    pass
fi

echo "Thread sanitizer sources"

# What is left out of the sanitized build has to be a suite the job does not
# run and nothing else: a helper left out stops the build, but a suite left
# out is a test that did not run.
sanitized_sources="$repository_root/Scripts/sanitized-sources.sh"
sources_tests="$work/sanitized/SomeTests"
sources_config="$work/sanitized/out/sanitized.xcconfig"
mkdir -p "$sources_tests/Deep"
cat > "$sources_tests/KeptTests.swift" <<'FIXTURE'
@Suite("A kept suite")
struct KeptTests {
    @Test func one() { _ = Stub() }
}

private struct Stub {}
FIXTURE
cat > "$sources_tests/KeptTests+More.swift" <<'FIXTURE'
extension KeptTests {
    // Nothing like NamedTests.
    @Test func two() { _ = "\(SharedStub())" }
}
FIXTURE
# Suites nobody named that stay whole: one for the stub a kept suite uses, and
# one for the type nested in it that the stub uses.
cat > "$sources_tests/StubbedTests.swift" <<'FIXTURE'
final class SharedStub { let rig = RigTests.Sandbox() }

@Suite struct StubbedTests {
    @Test func one() {}
}
FIXTURE
cat > "$sources_tests/StubbedTests+More.swift" <<'FIXTURE'
extension StubbedTests {
    @Test func two() {}
}
FIXTURE
cat > "$sources_tests/RigTests.swift" <<'FIXTURE'
@Suite struct RigTests {
    @Test func one() {}
}
FIXTURE
cat > "$sources_tests/RigTests+Sandbox.swift" <<'FIXTURE'
extension RigTests {
    struct Sandbox {}
}
FIXTURE
cat > "$sources_tests/Deep/OtherTests.swift" <<'FIXTURE'
// struct KeptTests, named in a comment
@Suite(
    "Another",
    .serialized
)
@MainActor
final class OtherTests {
    @Test func one() {}
}

private struct Stub {}
FIXTURE
cat > "$sources_tests/Deep/OtherTests+Helpers.swift" <<'FIXTURE'
extension OtherTests {
    func helper() {}
}
FIXTURE
# A suite by its @Test alone, as Swift Testing lets one be.
cat > "$sources_tests/PlainTests.swift" <<'FIXTURE'
struct PlainTests {
    @Test func one() {}
}
FIXTURE
# Its name on the kept list is only talk.
cat > "$sources_tests/NamedTests.swift" <<'FIXTURE'
@Suite("unlike struct KeptTests")
struct NamedTests {
    @Test func one() {}
}
FIXTURE
echo 'enum Umbrella {}' > "$sources_tests/Umbrella.swift"
cat > "$sources_tests/NestedTests.swift" <<'FIXTURE'
extension Umbrella {
    @Suite struct NestedTests {
        @Test func one() {}
    }
}
FIXTURE
cat > "$sources_tests/NestedTests+More.swift" <<'FIXTURE'
extension Umbrella.NestedTests {
    @Test func two() {}
}
FIXTURE
# Helpers, one of which only talks about a suite.
cat > "$sources_tests/Helper.swift" <<'FIXTURE'
/// Shared by `OtherTests`, whose every @Test uses it.
struct Helper {}
extension String { var shouted: String { uppercased() } }
FIXTURE

left_out() {
    sed -n 's/^SANITIZED_LEAVES_OUT_SomeTests = *//p' "$sources_config" | tr ' ' '\n' | LC_ALL=C sort | tr '\n' ' '
}

run_script "sanitized-sources leaves out the files of the suites not named, but for what a kept one uses" \
    "$sanitized_sources" --xcconfig "$sources_config" --tests "$sources_tests" KeptTests Umbrella
if expect_status 0 \
    && expect_contains "$(cat "$sources_config")" \
        'EXCLUDED_SOURCE_FILE_NAMES = $(inherited) $(SANITIZED_LEAVES_OUT_$(TARGET_NAME))' "the settings" \
    && expect_contains "$output" "Compiling 10 of the 14 files" "the summary"; then
    if [[ "$(left_out)" == "*/SomeTests/Deep/OtherTests+Helpers.swift */SomeTests/Deep/OtherTests.swift */SomeTests/NamedTests.swift */SomeTests/PlainTests.swift " ]]; then
        pass
    else
        fail "left out something else" "$(left_out)"
    fi
fi

run_script "sanitized-sources leaves an enclosing type's nested suites out whole" \
    "$sanitized_sources" --xcconfig "$sources_config" --tests "$sources_tests" KeptTests OtherTests PlainTests NamedTests
if expect_status 0; then
    if [[ "$(left_out)" == "*/SomeTests/NestedTests+More.swift */SomeTests/NestedTests.swift */SomeTests/Umbrella.swift " ]]; then
        pass
    else
        fail "left out something else" "$(left_out)"
    fi
fi

rm -f "$sources_config"
run_script "sanitized-sources refuses a suite no file declares" \
    "$sanitized_sources" --xcconfig "$sources_config" --tests "$sources_tests" KeptTests NestedTests Helper
if expect_status 1 \
    && expect_contains "$output" "NestedTests is on the sanitized list" "the error" \
    && expect_contains "$output" "Helper is on the sanitized list" "the error" \
    && expect_absent "$output" "KeptTests" "the error" \
    && [[ ! -e "$sources_config" ]]; then
    pass
fi

run_script "sanitized-sources refuses a call with no suite" \
    "$sanitized_sources" --xcconfig "$sources_config"
if expect_status 2; then
    pass
fi

echo "Thread sanitizer attempts"

# Only a run that never reached its first test is the machine. A race is the
# finding the job exists for, and a failed test is a result, so neither may be
# retried into a green job.
sanitized_runner="$repository_root/Scripts/run-sanitized-tests.sh"
tsan_work="$work/tsan"

# Stands in for `xcodebuild test`: attempt n prints attempt-n.out and exits
# with attempt-n.status, records its arguments, and says so if the result
# bundle of the attempt before it was left in its way.
cat > "$work/fake-sanitized-run" <<'STUB'
#!/usr/bin/env bash
count=$(( $(cat "$FAKE_TSAN_DIR/count" 2>/dev/null || echo 0) + 1 ))
echo "$count" > "$FAKE_TSAN_DIR/count"
printf '%s\n' "$*" >> "$FAKE_TSAN_DIR/arguments"
if [[ -e "$FAKE_TSAN_BUNDLE" ]]; then
    echo "stale result bundle"
fi
mkdir -p "$FAKE_TSAN_BUNDLE"
cat "$FAKE_TSAN_DIR/attempt-$count.out"
exit "$(cat "$FAKE_TSAN_DIR/attempt-$count.status")"
STUB
chmod +x "$work/fake-sanitized-run"

# Each argument after the description is one attempt, as `<status>:<output>`.
run_sanitized() {
    local description="$1" attempt=0 spec
    shift
    rm -rf "$tsan_work"
    mkdir -p "$tsan_work/fake"
    for spec in "$@"; do
        attempt=$(( attempt + 1 ))
        printf '%s\n' "${spec#*:}" > "$tsan_work/fake/attempt-$attempt.out"
        printf '%s\n' "${spec%%:*}" > "$tsan_work/fake/attempt-$attempt.status"
    done
    run_script "$description" env \
        FAKE_TSAN_DIR="$tsan_work/fake" FAKE_TSAN_BUNDLE="$tsan_work/logs/Sanitized.xcresult" \
        "$sanitized_runner" --logs "$tsan_work/logs" \
        --result-bundle "$tsan_work/logs/Sanitized.xcresult" \
        -- "$work/fake-sanitized-run" test -only-testing:OpenHikesTests/TileCacheTests
    ran="$(cat "$tsan_work/fake/count" 2>/dev/null || echo 0)"
}

expect_attempts() {
    if [[ "$ran" != "$1" ]]; then
        fail "ran $ran attempt(s), expected $1" "$output"
        return 1
    fi
}

run_sanitized "run-sanitized-tests passes a run that passes, once" \
    "0:Test Suite 'All tests' passed"
if expect_status 0 && expect_attempts 1 \
    && expect_contains "$(cat "$tsan_work/fake/arguments")" "test -only-testing:OpenHikesTests/TileCacheTests" "the command" \
    && expect_contains "$(cat "$tsan_work/logs/tsan-attempt-1.log")" "passed" "the attempt's log"; then
    pass
fi

run_sanitized "run-sanitized-tests fails a data race without a retry" \
    $'65:WARNING: ThreadSanitizer: data race (pid=4242)\n** TEST FAILED **' \
    "0:Test Suite 'All tests' passed"
if expect_status 1 && expect_attempts 1 \
    && expect_contains "$output" "ThreadSanitizer reported a data race" "the annotation"; then
    pass
fi

run_sanitized "run-sanitized-tests fails a test failure without a retry" \
    $'65:Test Case \'-[TileCacheTests testTrim]\' failed\n** TEST FAILED **' \
    "0:Test Suite 'All tests' passed"
if expect_status 1 && expect_attempts 1 \
    && expect_contains "$output" "failed with tests having started" "the annotation"; then
    pass
fi

# A race in a run that also never bootstrapped is still a race.
run_sanitized "run-sanitized-tests reads a race before a bootstrap failure" \
    $'65:WARNING: ThreadSanitizer: data race\nEarly unexpected exit, operation never finished bootstrapping' \
    "0:Test Suite 'All tests' passed"
if expect_status 1 && expect_attempts 1 \
    && expect_contains "$output" "data race" "the annotation"; then
    pass
fi

run_sanitized "run-sanitized-tests retries a run that never bootstrapped, on a fresh bundle" \
    $'65:ThreadSanitizer: SEGV\nEarly unexpected exit, operation never finished bootstrapping' \
    "0:Test Suite 'All tests' passed"
if expect_status 0 && expect_attempts 2 \
    && expect_contains "$output" "Attempt 1 died before running a test" "the warning" \
    && expect_absent "$output" "stale result bundle" "the second attempt" \
    && [[ -f "$tsan_work/logs/tsan-attempt-2.log" ]]; then
    pass
fi

run_sanitized "run-sanitized-tests gives up after two runs that never bootstrapped" \
    "65:Early unexpected exit, operation never finished bootstrapping" \
    "65:Testing failed while preparing to run tests" \
    "0:Test Suite 'All tests' passed"
if expect_status 1 && expect_attempts 2 \
    && expect_contains "$output" "never finished bootstrapping under TSan in 2 attempts" "the annotation"; then
    pass
fi

run_script "run-sanitized-tests needs a value with --logs" \
    "$sanitized_runner" --logs --result-bundle "$work/unused.xcresult" -- true
if expect_status 2 && expect_contains "$output" "Missing value for --logs" "the error"; then
    pass
fi

# The `--` before the command is not a value either.
run_script "run-sanitized-tests needs a value with --result-bundle" \
    "$sanitized_runner" --logs "$work/tsan-unused" --result-bundle -- true
if expect_status 2 && expect_contains "$output" "Missing value for --result-bundle" "the error"; then
    pass
fi

run_script "run-sanitized-tests refuses a call with no command" \
    "$sanitized_runner" --logs "$work/tsan-unused"
if expect_status 2; then
    pass
fi

echo "Archive contents"

# The archive job's one check of what ships. Its languages are read from the
# project, so these cases run it against a project of their own, with two
# languages besides English, and an archive built to match. One of them shares
# the array's opening line, which a reading by line would drop.
archive_gate="$repository_root/Scripts/check-archive.sh"
archive_root="$work/archive-repo"
mkdir -p "$archive_root/OpenHikes.xcodeproj" "$archive_root/OpenHikes/SimulatedLocations"
cat > "$archive_root/OpenHikes.xcodeproj/project.pbxproj" <<'FIXTURE'
// !$*UTF8*$!
{
	objects = {
		A85E85452FE3EBF500558639 /* Project object */ = {
			isa = PBXProject;
			developmentRegion = en;
			hasScannedForEncodings = 0;
			knownRegions = (de,
				en,
				Base,
				"hr",
			);
			mainGroup = A85E85442FE3EBF500558639;
		};
	};
	rootObject = A85E85452FE3EBF500558639 /* Project object */;
}
FIXTURE
echo '<gpx/>' > "$archive_root/OpenHikes/SimulatedLocations/ThumseeLoop.gpx"
: > "$archive_root/OpenHikes/SimulatedLocations/.DS_Store"

cat > "$stub_bin/lipo" <<'STUB'
#!/usr/bin/env bash
printf 'lipo %s\n' "$*" >> "$STUB_CALL_LOG"
printf '%s\n' "${STUB_LIPO_ARCHS-arm64}"
STUB
cat > "$stub_bin/nm" <<'STUB'
#!/usr/bin/env bash
printf 'nm %s\n' "$*" >> "$STUB_CALL_LOG"
printf '%s\n' "${STUB_NM_IMPORTS-_\$s5UIKit26LayoutRegionV3bar6onEdge6extentFZ}"
STUB
chmod +x "$stub_bin/lipo" "$stub_bin/nm"

# A whole archive: the four products, each with both languages, and the dSYMs.
make_archive() {
    local archive="$1" product language
    rm -rf "$archive"
    local app="$archive/Products/Applications/OpenHikes.app"
    for product in "$app" "$app/PlugIns/OpenWidgetExtension.appex" \
        "$app/Watch/OpenHikesWatch.app" \
        "$app/Watch/OpenHikesWatch.app/PlugIns/OpenHikesWatchWidgets.appex"; do
        for language in de hr; do
            mkdir -p "$product/$language.lproj"
        done
    done
    : > "$app/OpenHikes"
    mkdir -p "$archive/dSYMs/OpenHikes.app.dSYM" "$archive/dSYMs/OpenWidgetExtension.appex.dSYM"
}

archive="$work/OpenHikes.xcarchive"
archived_app="$archive/Products/Applications/OpenHikes.app"
watch_widgets="$archived_app/Watch/OpenHikesWatch.app/PlugIns/OpenHikesWatchWidgets.appex"

run_archive() {
    run_script "$1" env OPENHIKES_REPOSITORY_ROOT="$archive_root" "$archive_gate" "$archive"
}

make_archive "$archive"
run_archive "check-archive passes an archive that carries every product's languages"
if expect_status 0 \
    && expect_contains "$output" "ok      $watch_widgets/hr.lproj" "the checks" \
    && expect_contains "$output" "ok      the bar layout region is compiled in" "the checks" \
    && expect_contains "$output" "no StoreKit configuration or UI-test fixture" "the checks" \
    && expect_absent "$output" "en.lproj" "the checks" \
    && expect_absent "$output" "Base.lproj" "the checks"; then
    pass
fi

make_archive "$archive"
rm -rf "$watch_widgets/hr.lproj"
run_archive "check-archive fails an archive missing one product's hr.lproj"
if expect_status 1 \
    && expect_contains "$output" "::error::The archive is missing $watch_widgets/hr.lproj" "the annotation" \
    && expect_contains "$output" "ok      $watch_widgets/de.lproj" "the checks"; then
    pass
fi

make_archive "$archive"
rm -rf "$archive/Products/Applications/OpenHikes.app/de.lproj"
run_archive "check-archive fails an archive missing the language on knownRegions' opening line"
if expect_status 1 \
    && expect_contains "$output" "::error::The archive is missing $archived_app/de.lproj" "the annotation"; then
    pass
fi

make_archive "$archive"
rm -rf "$archive/dSYMs/OpenWidgetExtension.appex.dSYM"
run_archive "check-archive fails an archive without the widget's dSYM"
if expect_status 1 \
    && expect_contains "$output" "missing $archive/dSYMs/OpenWidgetExtension.appex.dSYM" "the annotation"; then
    pass
fi

make_archive "$archive"
STUB_LIPO_ARCHS="x86_64" run_archive "check-archive fails a binary with no device slice"
if expect_status 1 && expect_contains "$output" "no arm64 slice" "the annotation"; then
    pass
fi

make_archive "$archive"
STUB_NM_IMPORTS="_objc_msgSend" run_archive "check-archive fails an app built without the newer SDK's bar layout"
if expect_status 1 && expect_contains "$output" "never asks UIKit for a bar's layout region" "the annotation"; then
    pass
fi

make_archive "$archive"
echo '<gpx/>' > "$archived_app/ThumseeLoop.gpx"
mkdir -p "$archived_app/Configuration"
: > "$archived_app/Configuration/OpenHikes.storekit"
run_archive "check-archive fails an app carrying a UI-test fixture and a StoreKit configuration"
if expect_status 1 \
    && expect_contains "$output" "UI-test fixture in the archived app: ThumseeLoop.gpx" "the annotation" \
    && expect_contains "$output" "StoreKit configuration in the archived app: Configuration/OpenHikes.storekit" "the annotation" \
    && expect_absent "$output" "fixture in the archived app: .DS_Store" "the annotation"; then
    pass
fi

# A project read as having no languages but English is a check of nothing.
english_root="$work/archive-repo-english"
mkdir -p "$english_root/OpenHikes.xcodeproj"
cp -R "$archive_root/OpenHikes" "$english_root/"
printf '{ objects = { P = { isa = PBXProject; knownRegions = (en, Base); }; }; rootObject = P; }\n' \
    > "$english_root/OpenHikes.xcodeproj/project.pbxproj"
make_archive "$archive"
run_script "check-archive refuses a project with no language but English" \
    env OPENHIKES_REPOSITORY_ROOT="$english_root" "$archive_gate" "$archive"
if expect_status 1 && expect_contains "$output" "Found no languages but English" "the annotation"; then
    pass
fi

# And the project itself: every language it knows is looked for, so a new one
# is checked from the change that adds it.
rm -rf "$archive"
mkdir -p "$archive"
run_script "check-archive looks for every language the real project knows" "$archive_gate" "$archive"
if expect_status 1 \
    && expect_contains "$output" "missing $watch_widgets/de.lproj" "the checks" \
    && expect_contains "$output" "missing $watch_widgets/hr.lproj" "the checks" \
    && expect_absent "$output" "en.lproj" "the checks" \
    && expect_absent "$output" "Base.lproj" "the checks"; then
    pass
fi

echo "TestFlight release"

release_work="$work/release"
mkdir -p "$release_work"

# A repository of its own, so the tags read are the fixture's and never this
# checkout's. The script reads the tags of the repository it is run in.
release_version="$repository_root/Scripts/release-version.sh"
release_repository="$release_work/repository"
git init -q "$release_repository"
git -C "$release_repository" -c user.name=Fixture -c user.email=fixture@example.com \
    -c commit.gpgsign=false -c core.hooksPath=/dev/null commit -q --allow-empty -m "Fixture"
run_release_version() {
    ( cd "$release_repository" && "$release_version" "$@" )
}

# What a checkout that fetched no tags looks like. None of these is of the shape
# the workflow makes, so none says the release tags are here.
for fixture_tag in v1.4-rc1 v1.4-20-rc1 vacation; do
    git -C "$release_repository" tag "$fixture_tag"
done
for chosen in "" 3; do
    run_script "release-version refuses a checkout with no release tag${chosen:+, given a build}" \
        run_release_version --version 1.5 ${chosen:+--build "$chosen"}
    if expect_status 1 \
        && expect_contains "$output" "no release tag here" "the error" \
        && expect_absent "$output" "tag=" "the output"; then
        pass
    fi
done

# Compared as numbers: as text, 9 sorts above 10, and 030 is 24 to shell
# arithmetic. The tags above name no build, and 1.4.1's builds are not 1.4's.
for fixture_tag in v1.4-9 v1.4-10 v1.4.1-030; do
    git -C "$release_repository" tag "$fixture_tag"
done
run_script "release-version counts on from the version's highest tagged build" \
    run_release_version --version 1.4
if expect_status 0 && expect_contains "$output" $'build=11\ntag=v1.4-11' "the output"; then
    pass
fi

run_script "release-version starts a new version at build 1" \
    run_release_version --version 1.5
if expect_status 0 && expect_contains "$output" $'version=1.5\nbuild=1\ntag=v1.5-1' "the output"; then
    pass
fi

# A build typed for a version that already has a higher one, whose own tag is
# free: App Store Connect would refuse it only after the archive.
run_script "release-version refuses a chosen build below one the version has tagged" \
    run_release_version --version 1.4.1 --build 1
if expect_status 1 \
    && expect_contains "$output" "1.4.1 already has build 30, tagged v1.4.1-030" "the error" \
    && expect_contains "$output" "The next free build is 31." "the error" \
    && expect_absent "$output" "tag=" "the output"; then
    pass
fi

run_script "release-version takes the build it is given" \
    run_release_version --version 1.5.1 --build 40
if expect_status 0 && expect_contains "$output" $'version=1.5.1\nbuild=40\ntag=v1.5.1-40' "the output"; then
    pass
fi

# The way past an upload from Xcode that was never tagged: any build above
# the highest this repository knows for the version, from the next free one.
for chosen in 11 12; do
    run_script "release-version takes the chosen build $chosen, above the version's highest" \
        run_release_version --version 1.4 --build "$chosen"
    if expect_status 0 \
        && expect_contains "$output" $'version=1.4\nbuild='"$chosen"$'\ntag=v1.4-'"$chosen" "the output"; then
        pass
    fi
done

# 2^64, which shell arithmetic wraps to 0.
run_script "release-version takes a chosen build too long for shell arithmetic" \
    run_release_version --version 1.4 --build 18446744073709551616
if expect_status 0 && expect_contains "$output" $'build=18446744073709551616\ntag=v1.4-18446744073709551616' "the output"; then
    pass
fi

run_script "release-version refuses a build that was already uploaded" \
    run_release_version --version 1.4 --build 10
if expect_status 1 \
    && expect_contains "$output" "v1.4-10 already exists" "the error" \
    && expect_contains "$output" "The next free build is 11." "the error" \
    && expect_absent "$output" "tag=" "the output"; then
    pass
fi

for malformed in 1.5beta 1.2.3.4 1.05 v1.5; do
    run_script "release-version refuses the version '$malformed'" \
        run_release_version --version "$malformed"
    if expect_status 2 && expect_contains "$output" "is not a version" "the error"; then
        pass
    fi
done

run_script "release-version refuses a build that is not a whole number" \
    run_release_version --version 1.5 --build 3a
if expect_status 2 && expect_contains "$output" "is not a build number" "the error"; then
    pass
fi

run_script "release-version needs a value with --build" \
    run_release_version --build --version 1.5
if expect_status 2 && expect_contains "$output" "Missing value for --build" "the error"; then
    pass
fi

run_script "release-version requires a version" \
    run_release_version
if expect_status 2 && expect_contains "$output" "--version is required" "the error"; then
    pass
fi

echo "Lint argument handling"

lint="$repository_root/Scripts/lint.sh"
# The pin, asked of the script that reads it out of Package.resolved.
export STUB_SWIFTLINT_VERSION="$("$lint" --pinned-version)"
unset STUB_SWIFTLINT_STATUS STUB_SWIFTLINT_OUTPUT || true

run_script "lint with no arguments lints once and reports clean" "$lint"
if expect_status 0 \
    && expect_contains "$calls" "swiftlint lint --strict --quiet --force-exclude" "the recorded calls" \
    && expect_absent "$calls" "--fix" "the recorded calls" \
    && expect_contains "$output" "SwiftLint clean" "the output"; then
    pass
fi

run_script "lint --fix corrects and then re-lints" "$lint" --fix
if expect_status 0 \
    && expect_contains "$calls" "swiftlint lint --fix --quiet --force-exclude" "the recorded calls" \
    && expect_contains "$calls" "swiftlint lint --strict --quiet --force-exclude" "the recorded calls" \
    && expect_contains "$output" "SwiftLint clean" "the output"; then
    pass
fi

run_script "lint --help prints the options without linting" "$lint" --help
if expect_status 0 \
    && expect_contains "$output" "Usage: Scripts/lint.sh" "the help" \
    && expect_absent "$calls" "swiftlint lint" "the recorded calls"; then
    pass
fi

# The four below are the ones a parser that reads only $1 gets wrong.
run_script "lint rejects an unknown option after --help" "$lint" --help --not-a-real-option
if expect_status 64 \
    && expect_contains "$output" "unknown option '--not-a-real-option'" "the error" \
    && expect_absent "$calls" "swiftlint lint" "the recorded calls"; then
    pass
fi

run_script "lint rejects an unknown option after --fix" "$lint" --fix --not-a-real-option
if expect_status 64 \
    && expect_contains "$output" "unknown option '--not-a-real-option'" "the error" \
    && expect_absent "$calls" "swiftlint lint" "the recorded calls"; then
    pass
fi

run_script "lint rejects a trailing operand" "$lint" --fix Sources
if expect_status 64 && expect_contains "$output" "unknown option 'Sources'" "the error"; then
    pass
fi

run_script "lint rejects a single unknown option" "$lint" --strict
if expect_status 64 && expect_contains "$output" "unknown option '--strict'" "the error"; then
    pass
fi

# CI's install step asks for the version this way. The project's own
# Package.resolved is the fixture, and the expected answer is read by a second
# route, a text scan, so the case holds whichever versions the file pins.
swiftlint_resolved="$repository_root/OpenHikes.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
expected_pin="$(awk '/"identity" *: *"swiftlintplugins"/ { found = 1 }
    found && /"version" *:/ { gsub(/[^0-9.]/, ""); print; exit }' "$swiftlint_resolved")"
run_script "lint --pinned-version reads SwiftLintPlugins' pin out of Package.resolved" \
    "$lint" --pinned-version
if expect_status 0 && expect_absent "$calls" "swiftlint" "the recorded calls"; then
    if [[ -n "$expected_pin" && "$output" == "$expected_pin" ]]; then
        pass
    else
        fail "expected SwiftLintPlugins' pin, ${expected_pin:-which Package.resolved does not name}" \
            "$output"
    fi
fi

# Without a SwiftLintPlugins version the lint could not run, which is not a
# clean one. In the first three every other pin is still there.
mkdir -p "$work/resolved"
sed 's/"swiftlintplugins"/"renamed-plugin"/' "$swiftlint_resolved" > "$work/resolved/renamed.json"
jq '(.pins[] | select(.identity == "swiftlintplugins").state) |= {branch: "main", revision}' "$swiftlint_resolved" \
    > "$work/resolved/on-a-branch.json"
jq '(.pins[] | select(.identity == "swiftlintplugins").state.version) = {}' "$swiftlint_resolved" \
    > "$work/resolved/version-object.json"
printf '{"pins": []}' > "$work/resolved/no-pins.json"
sed '$d' "$swiftlint_resolved" > "$work/resolved/cut-short.json"
: > "$work/resolved/empty.json"
for resolved in renamed on-a-branch version-object no-pins cut-short empty missing; do
    OPENHIKES_SWIFTLINT_RESOLVED="$work/resolved/$resolved.json" \
        run_script "lint refuses to run without a SwiftLintPlugins version ($resolved)" "$lint"
    if expect_status 1 \
        && expect_contains "$output" "pins no version of SwiftLintPlugins" "the error" \
        && expect_absent "$calls" "swiftlint lint" "the recorded calls"; then
        pass
    fi
done

run_script "lint --pinned-version takes no --fix" "$lint" --pinned-version --fix
if expect_status 64 && expect_absent "$calls" "swiftlint" "the recorded calls"; then
    pass
fi

# The verdict names the version that ran, never the pin.
pinned_version="$("$lint" --pinned-version)"
export STUB_SWIFTLINT_VERSION="$pinned_version-drifted"

run_script "lint credits a clean verdict to the version that ran" "$lint"
if expect_status 0 \
    && expect_contains "$output" "swiftlint $STUB_SWIFTLINT_VERSION installed" "the warning" \
    && expect_contains "$output" \
        "SwiftLint clean ($STUB_SWIFTLINT_VERSION, --strict; CI pins $pinned_version)." \
        "the output"; then
    pass
fi

export STUB_SWIFTLINT_STATUS=2
run_script "lint credits a violation verdict to the version that ran" "$lint"
if expect_status 2 \
    && expect_contains "$output" \
        "found violations ($STUB_SWIFTLINT_VERSION, --strict; CI pins $pinned_version)." \
        "the error"; then
    pass
fi
unset STUB_SWIFTLINT_STATUS

export STUB_SWIFTLINT_VERSION="$pinned_version"

echo "Periphery configuration"

periphery="$repository_root/Scripts/periphery.sh"
# The pin, read out of the script that holds it.
periphery_pin="$(sed -n 's/^pinned="\(.*\)"$/\1/p' "$periphery")"
export STUB_PERIPHERY_VERSION="$periphery_pin"
unset STUB_PERIPHERY_STATUS STUB_PERIPHERY_OUTPUT STUB_XCODEBUILD_STATUS || true
# Every case that reaches the build names a folder under the suite's own
# scratch directory, because the script writes its build log into the folder
# and the default one is inside the working tree.
periphery_derived_data="$work/periphery-derived-data"

# Periphery's own build shares one index between every checkout on the machine,
# so the script builds into the folder it was given, scans exactly that folder's
# index, and Periphery builds nothing.
run_script "periphery scans the index it built, in the folder it was given" \
    "$periphery" --derived-data "$periphery_derived_data"
if expect_status 0 \
    && expect_contains "$calls" "periphery scan --quiet --disable-update-check" \
        "the recorded calls" \
    && expect_absent "$calls" "--exclude-tests" "the recorded calls" \
    && expect_contains "$output" "No unused code detected" "the output" \
    && expect_contains "$calls" \
        "xcodebuild -project OpenHikes.xcodeproj -scheme OpenHikes -parallelizeTargets -derivedDataPath $periphery_derived_data -quiet build-for-testing" \
        "the recorded calls" \
    && expect_contains "$calls" "COMPILER_INDEX_STORE_ENABLE=YES" "the recorded calls" \
    && expect_contains "$calls" "-skipPackagePluginValidation -destination generic/platform=iOS Simulator" \
        "the recorded calls" \
    && expect_contains "$calls" \
        "--index-store-path $periphery_derived_data/Index.noindex/DataStore" \
        "the recorded calls"; then
    pass
fi

export STUB_XCODEBUILD_STATUS=65
run_script "periphery does not scan when its build failed" "$periphery" \
    --derived-data "$periphery_derived_data"
if expect_status 1 \
    && expect_contains "$output" "the build Periphery reads its index from failed" "the error" \
    && expect_absent "$calls" "periphery scan" "the recorded calls"; then
    pass
fi
unset STUB_XCODEBUILD_STATUS

run_script "periphery --derived-data needs a path" "$periphery" --derived-data
if expect_status 2 \
    && expect_contains "$output" "Missing value for --derived-data" "the error" \
    && expect_absent "$calls" "xcodebuild" "the recorded calls"; then
    pass
fi

run_script "periphery --derived-data does not take the next option for its path" \
    "$periphery" --derived-data --exclude-tests
if expect_status 2 \
    && expect_contains "$output" "Missing value for --derived-data" "the error" \
    && expect_absent "$calls" "xcodebuild" "the recorded calls"; then
    pass
fi

run_script "periphery --exclude-tests reaches the scan" "$periphery" --exclude-tests \
    --derived-data "$periphery_derived_data"
if expect_status 0 \
    && expect_contains "$calls" "--exclude-tests" "the recorded calls"; then
    pass
fi

# A Periphery that did not understand the configuration says so in a line above
# an otherwise ordinary, and clean, result.
export STUB_PERIPHERY_OUTPUT="warning: .periphery.yml: invalid key 'retain_hashable_properties'
* No unused code detected."
run_script "periphery fails a scan that did not read .periphery.yml" "$periphery" \
    --derived-data "$periphery_derived_data"
if expect_status 1 \
    && expect_contains "$output" "did not read .periphery.yml as written" "the error"; then
    pass
fi

export STUB_PERIPHERY_OUTPUT="error: The '--targets' option is required."
export STUB_PERIPHERY_STATUS=1
run_script "periphery reports a missing option as a broken config, not a finding" "$periphery" \
    --derived-data "$periphery_derived_data"
if expect_status 1 \
    && expect_contains "$output" "did not read .periphery.yml as written" "the error"; then
    pass
fi
unset STUB_PERIPHERY_OUTPUT STUB_PERIPHERY_STATUS

export STUB_PERIPHERY_STATUS=1
run_script "periphery reports a scan that could not complete" "$periphery" \
    --derived-data "$periphery_derived_data"
if expect_status 1 \
    && expect_contains "$output" "nothing was analysed" "the error"; then
    pass
fi
unset STUB_PERIPHERY_STATUS

# An error rather than a warning: 2.21.2 reads none of .periphery.yml and still
# prints a clean result. It stays older than the pin however far that moves.
export STUB_PERIPHERY_VERSION="2.21.2"
run_script "periphery refuses a version older than the pin" "$periphery"
if expect_status 1 \
    && expect_contains "$output" "2.21.2 installed" "the error" \
    && expect_absent "$calls" "periphery scan" "the recorded calls"; then
    pass
fi

# Far enough above the pin to stay newer than any it moves to.
export STUB_PERIPHERY_VERSION="99.0.0"
run_script "periphery warns about a version newer than the pin and scans on" "$periphery" \
    --derived-data "$periphery_derived_data"
if expect_status 0 \
    && expect_contains "$output" "99.0.0 installed" "the warning" \
    && expect_contains "$calls" "periphery scan" "the recorded calls"; then
    pass
fi
export STUB_PERIPHERY_VERSION="$periphery_pin"

run_script "periphery --help prints the options without scanning" "$periphery" --help
if expect_status 0 \
    && expect_contains "$output" "Usage: Scripts/periphery.sh" "the help" \
    && expect_contains "$output" ".build/periphery" "the help" \
    && expect_absent "$calls" "periphery scan" "the recorded calls"; then
    pass
fi

run_script "periphery rejects an unknown option after --exclude-tests" \
    "$periphery" --exclude-tests --not-a-real-option
if expect_status 2 \
    && expect_contains "$output" "unknown option '--not-a-real-option'" "the error" \
    && expect_absent "$calls" "periphery scan" "the recorded calls"; then
    pass
fi

echo "Selection rejections"

# xcodebuild would drop a name that does not exist and still exit 0, so it has
# to be refused here.
run_script "run-ui-tests rejects a test method no class declares" \
    "$ui_tests" --device "iPhone 17 Pro" --test testThisWasNeverWritten --dry-run
if expect_status 2 \
    && expect_contains "$output" "Unknown test: testThisWasNeverWritten" "the error" \
    && expect_contains "$output" "Available tests:" "the error" \
    && expect_absent "$calls" "xcodebuild" "the recorded calls"; then
    pass
fi

run_script "run-ui-tests rejects a class the functional list does not carry" \
    "$ui_tests" --device "iPhone 17 Pro" --suite LaunchPerformanceUITests --dry-run
if expect_status 2 \
    && expect_contains "$output" "Unknown suite: LaunchPerformanceUITests" "the error" \
    && expect_contains "$output" "Available suites:" "the error"; then
    pass
fi

# The pair is checked rather than each half, or it would run nothing.
run_script "run-ui-tests rejects a test that belongs to another class" \
    "$ui_tests" --device "iPhone 17 Pro" --suite SettingsUITests --test "$recording_test" --dry-run
if expect_status 2 \
    && expect_contains "$output" "Unknown test: SettingsUITests/$recording_test" "the error"; then
    pass
fi

echo "Listing"

# --list and --test read the same `Suite+Something.swift` extensions.
run_script "run-ui-tests --list names tests without running anything" \
    "$ui_tests" --list
if expect_status 0 \
    && expect_contains "$output" "RecordingUITests/$recording_test" "the listing" \
    && expect_contains "$output" "SettingsUITests/" "the listing" \
    && expect_absent "$calls" "xcodebuild" "the recorded calls"; then
    pass
fi

run_script "run-ui-tests --list after --suite lists that class alone" \
    "$ui_tests" --suite SettingsUITests --list
if expect_status 0 \
    && expect_contains "$output" "SettingsUITests/" "the listing" \
    && expect_absent "$output" "RecordingUITests/" "the listing"; then
    pass
fi

# A class left off the script's `suites` list is one --all never runs, with a
# green summary. Every `XCTestCase` in the bundle has to be in the invocation,
# bar `ScreenshotUITests`, which the screenshot scripts run. Serial, the pinned
# tests run in that same pass, not twice.
run_script "run-ui-tests --all --serial selects every UI test class, in one pass on one simulator" \
    "$ui_tests" --device "iPhone 17 Pro" --all --serial --dry-run
if expect_status 0 \
    && expect_absent "$output" "-parallel-testing-enabled" "the printed invocation" \
    && expect_absent "$output" "Workers:" "the printed summary" \
    && expect_absent "$output" "-skip-testing:$ui_bundle/$pinned_test" "the printed invocation" \
    && expect_absent "$output" "-only-testing:$ui_bundle/$pinned_test" "the printed invocation"; then
    unselected=()
    while read -r class; do
        [[ "$class" == "ScreenshotUITests" ]] && continue
        [[ "$output" == *"-only-testing:$ui_bundle/$class "* ]] || unselected+=("$class")
    done < <(grep -rhoE 'class [A-Za-z0-9_]+: XCTestCase' "$repository_root/$ui_bundle" \
        | sed -E 's/^class ([A-Za-z0-9_]+):.*/\1/' | sort -u)
    if (( ${#unselected[@]} == 0 )); then
        pass
    else
        fail "--all does not select ${unselected[*]}; add them to \`suites\` in Scripts/run-ui-tests.sh" "$output"
    fi
fi

echo "Verbose output"

run_script "run-ui-tests --verbose passes xcodebuild's own output through" \
    "$ui_tests" --device "iPhone 17 Pro" --verbose
if expect_status 0 \
    && expect_contains "$output" "Test Suite 'All tests' passed" "the run output" \
    && expect_contains "$output" "UI tests passed." "the run output"; then
    pass
fi

# The status a failed run reports has to be xcodebuild's own.
STUB_XCODEBUILD_STATUS=65 \
    run_script "run-ui-tests --verbose keeps xcodebuild's failing status" \
        "$ui_tests" --device "iPhone 17 Pro" --verbose
if expect_status 65 && expect_contains "$output" "UI tests failed." "the error"; then
    pass
fi

echo "Simulated hike playback"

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
if expect_status 0 \
    && expect_contains "$output" "Waypoints: 4" "the summary" \
    && expect_contains "$output" "Playback: 12 m/s, updates every 1 s" "the summary" \
    && expect_absent "$calls" "xcrun simctl location" "the recorded calls"; then
    pass
fi

run_script "simulate-hike --points replays only the first points" \
    "$simulate_hike" start --device "$pro_udid" --route "$route_gpx" --points 2 --dry-run
if expect_status 0 && expect_contains "$output" "Waypoints: 2" "the summary"; then
    pass
fi

# --full is `--points 0`, and the distinction matters: 0 is the only value that
# means the whole track, since 1 is refused and everything else is a ceiling.
run_script "simulate-hike --full replays the whole track" \
    "$simulate_hike" start --device "$pro_udid" --route "$route_gpx" --points 2 --full --dry-run
if expect_status 0 && expect_contains "$output" "Waypoints: 4" "the summary"; then
    pass
fi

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
if expect_status 0 \
    && expect_contains "$output" "Waypoints: 8000 (47.500000,12.600000 -> 47.507999,12.607999)" \
        "the summary"; then
    pass
fi

run_script "simulate-hike hands the waypoints and the playback options to simctl" \
    "$simulate_hike" start --device "$pro_udid" --route "$route_gpx" --speed 4 --interval 2
if expect_status 0 \
    && expect_contains "$calls" "xcrun simctl location $pro_udid start --speed=4 --interval=2 -" \
        "the recorded calls"; then
    pass
fi

# The zero tests are numeric on purpose: a textual comparison lets "0.0" and
# "00" through, and both divide by zero when the playback loop derives its step.
run_script "simulate-hike refuses a speed of zero" \
    "$simulate_hike" start --device "$pro_udid" --route "$route_gpx" --speed 0.0
if expect_status 2 \
    && expect_contains "$output" "--speed must be a positive number" "the error" \
    && expect_absent "$calls" "xcrun simctl location" "the recorded calls"; then
    pass
fi

run_script "simulate-hike refuses a speed that is not a number" \
    "$simulate_hike" start --device "$pro_udid" --route "$route_gpx" --speed fast
if expect_status 2 && expect_contains "$output" "--speed must be a positive number" "the error"; then
    pass
fi

run_script "simulate-hike refuses an interval of zero" \
    "$simulate_hike" start --device "$pro_udid" --route "$route_gpx" --interval 00
if expect_status 2 && expect_contains "$output" "--interval must be a positive number" "the error"; then
    pass
fi

# The floor is two points, and 0 is the whole route.
run_script "simulate-hike refuses a single-point replay" \
    "$simulate_hike" start --device "$pro_udid" --route "$route_gpx" --points 1
if expect_status 2 && expect_contains "$output" "at least 2" "the error"; then
    pass
fi

run_script "simulate-hike refuses a fractional point count" \
    "$simulate_hike" start --device "$pro_udid" --route "$route_gpx" --points 2.5
if expect_status 2 && expect_contains "$output" "--points must be an integer" "the error"; then
    pass
fi

run_script "simulate-hike refuses an option with no value" \
    "$simulate_hike" start --device
if expect_status 2 && expect_contains "$output" "Missing value for --device" "the error"; then
    pass
fi

run_script "simulate-hike refuses an unknown option" \
    "$simulate_hike" start --device "$pro_udid" --backwards
if expect_status 2 && expect_contains "$output" "Unknown option: --backwards" "the error"; then
    pass
fi

run_script "simulate-hike refuses an action it does not have" \
    "$simulate_hike" rewind --device "$pro_udid"
if expect_status 2 && expect_contains "$output" "Unknown action: rewind" "the error"; then
    pass
fi

run_script "simulate-hike reports a route file that is not there" \
    "$simulate_hike" start --device "$pro_udid" --route "$work/no-such-route.gpx"
if expect_status 1 && expect_contains "$output" "GPX route not found" "the error"; then
    pass
fi

broken_gpx="$work/broken.gpx"
echo '<gpx version="1.1"><trk><trkseg><trkpt lat="47.718420" lon="12.831774"></trkseg></trk></gpx>' > "$broken_gpx"
run_script "simulate-hike says why it cannot read a broken route file" \
    "$simulate_hike" start --device "$pro_udid" --route "$broken_gpx"
if expect_status 1 \
    && expect_contains "$output" "parser error" "xmllint's error" \
    && expect_contains "$output" "$broken_gpx is not a readable GPX file" "the error" \
    && expect_absent "$calls" "xcrun simctl location" "the recorded calls"; then
    pass
fi

# A track with one point parses, summarises and would then ask simctl to
# interpolate between a place and itself.
run_script "simulate-hike refuses a track with one point" \
    "$simulate_hike" start --device "$pro_udid" --route "$one_point_gpx" --dry-run
if expect_status 1 \
    && expect_contains "$output" "at least two track points" "the error" \
    && expect_absent "$calls" "xcrun simctl location" "the recorded calls"; then
    pass
fi

run_script "simulate-hike stop clears the simulated location" \
    "$simulate_hike" stop --device "$pro_udid"
if expect_status 0 \
    && expect_contains "$calls" "xcrun simctl location $pro_udid clear" "the recorded calls" \
    && expect_contains "$output" "Cleared simulated location" "the output"; then
    pass
fi

# Stop's own --dry-run branch comes before every check the start path makes.
run_script "simulate-hike stop --dry-run touches nothing" \
    "$simulate_hike" stop --device "$pro_udid" --dry-run
if expect_status 0 \
    && expect_contains "$output" "Would clear simulated location on $pro_udid" "the output" \
    && expect_absent "$calls" "xcrun simctl location" "the recorded calls"; then
    pass
fi

run_script "simulate-hike --help prints the usage without touching a device" \
    "$simulate_hike" --help
if expect_status 0 \
    && expect_contains "$output" "Usage: Scripts/simulate-hike.sh" "the help" \
    && expect_absent "$calls" "xcrun simctl location" "the recorded calls"; then
    pass
fi

echo "String catalog order"

# Scripts/lib/sort-string-catalogs.swift rewrites every catalog in the
# repository on each sync, so what it must never do is change one: only whole
# entries move, and each keeps its own text — the IDE's blank line inside an
# empty entry, and the one comma that marks every entry but the last.
catalog_sorter="$repository_root/Scripts/lib/sort-string-catalogs.swift"
catalog_work="$work/catalogs"
mkdir -p "$catalog_work"

# The order `xcstringstool sync` writes: bytes, so both capitals come first
# and the straight apostrophe sorts away from the curly one.
cat > "$catalog_work/byte-order.xcstrings" <<'CATALOG'
{
  "sourceLanguage" : "en",
  "strings" : {
    "Add More Photos" : {

    },
    "Add a photo" : {

    },
    "Couldn't finish" : {

    },
    "Couldn’t Add Photo" : {
      "localizations" : {
        "en" : {
          "stringUnit" : {
            "state" : "new",
            "value" : "Couldn’t Add Photo"
          }
        }
      }
    },
    "Delete Photo" : {
      "comment" : "A button"
    },
    "Delete photo" : {

    }
  },
  "version" : "1.1"
}
CATALOG
# The order Xcode's IDE saves the same catalog in.
cat > "$catalog_work/ide-order.xcstrings" <<'CATALOG'
{
  "sourceLanguage" : "en",
  "strings" : {
    "Add a photo" : {

    },
    "Add More Photos" : {

    },
    "Couldn’t Add Photo" : {
      "localizations" : {
        "en" : {
          "stringUnit" : {
            "state" : "new",
            "value" : "Couldn’t Add Photo"
          }
        }
      }
    },
    "Couldn't finish" : {

    },
    "Delete photo" : {

    },
    "Delete Photo" : {
      "comment" : "A button"
    }
  },
  "version" : "1.1"
}
CATALOG

cp "$catalog_work/byte-order.xcstrings" "$catalog_work/sorted.xcstrings"
run_script "sort-string-catalogs writes the IDE's order and nothing else" \
    swift "$catalog_sorter" "$catalog_work/sorted.xcstrings"
if expect_status 0; then
    if cmp -s "$catalog_work/sorted.xcstrings" "$catalog_work/ide-order.xcstrings"; then
        pass
    else
        fail "the sorted catalog is not the IDE's" \
            "$(diff "$catalog_work/ide-order.xcstrings" "$catalog_work/sorted.xcstrings" || true)"
    fi
fi

cp "$catalog_work/ide-order.xcstrings" "$catalog_work/already.xcstrings"
run_script "sort-string-catalogs leaves a catalog in the IDE's order as it was" \
    swift "$catalog_sorter" "$catalog_work/already.xcstrings"
if expect_status 0; then
    if cmp -s "$catalog_work/already.xcstrings" "$catalog_work/ide-order.xcstrings"; then
        pass
    else
        fail "a sorted catalog was rewritten" \
            "$(diff "$catalog_work/ide-order.xcstrings" "$catalog_work/already.xcstrings" || true)"
    fi
fi

# Two spaces short on its entries, as a hand edit or another tool might leave
# it: not the layout this reads, so it must be refused rather than reshuffled.
sed 's/^    /  /' "$catalog_work/byte-order.xcstrings" > "$catalog_work/unexpected.xcstrings"
cp "$catalog_work/unexpected.xcstrings" "$catalog_work/unexpected-before.xcstrings"
run_script "sort-string-catalogs refuses a layout it does not read and writes nothing" \
    swift "$catalog_sorter" "$catalog_work/unexpected.xcstrings"
if expect_status 1 && expect_contains "$output" "error:" "the output"; then
    if cmp -s "$catalog_work/unexpected.xcstrings" "$catalog_work/unexpected-before.xcstrings"; then
        pass
    else
        fail "the refused catalog was rewritten anyway"
    fi
fi

echo "String catalog check"

# A catalog behind the source has to be the exit status of --check, not a
# message. The stubbed xcstringstool stands in for the sync, and the derived
# data is a folder of empty .stringsdata files, one per target, which the script
# only needs to find.
catalog_check="$repository_root/Scripts/sync-string-catalogs.sh"
catalog_dd="$work/catalog-dd"
for target in OpenHikes OpenWidgetExtension OpenHikesWatch OpenHikesWatchWidgets; do
    target_dir="$catalog_dd/Build/Intermediates.noindex/OpenHikes.build/Debug-iphonesimulator/$target.build"
    mkdir -p "$target_dir"
    : > "$target_dir/Example.stringsdata"
done

unset STUB_CATALOG_BEHIND || true
catalog_hashes_before="$(shasum -a 256 \
    "$repository_root"/{OpenHikes,OpenWidget,OpenHikesWatch,OpenHikesWatchWidgets}/Localizable.xcstrings)"
run_script "sync-string-catalogs --check passes when every catalog is current" \
    "$catalog_check" --check "$catalog_dd"
if expect_status 0 \
    && expect_contains "$output" "current OpenHikes/Localizable.xcstrings" "the output" \
    && expect_contains "$calls" "swiftc -c -emit-localized-strings" "the shared extraction" \
    && expect_contains "$calls" "SharedTargetStrings.stringsdata" "the shared strings passed to sync"; then
    pass
fi

STUB_CATALOG_BEHIND=1 run_script "sync-string-catalogs --check exits 2 and names a catalog that is behind" \
    "$catalog_check" --check "$catalog_dd"
if expect_status 2 && expect_contains "$output" "OpenHikes/Localizable.xcstrings is out of date" "the output"; then
    pass
fi

run_script "sync-string-catalogs --check changes no catalog in the checkout" \
    shasum -a 256 \
    "$repository_root"/{OpenHikes,OpenWidget,OpenHikesWatch,OpenHikesWatchWidgets}/Localizable.xcstrings
if expect_status 0; then
    if [[ "$output" == "$catalog_hashes_before" ]]; then pass
    else fail "a catalog changed during --check"; fi
fi

STUB_SHARED_EXTRACTION_FAIL=1 run_script "sync refuses a failed shared extraction" \
    "$catalog_check" --check "$catalog_dd"
if expect_status 1 \
    && expect_contains "$output" "shared localized strings could not be extracted" "the error" \
    && expect_absent "$calls" "xcstringstool sync" "the rejected sync"; then
    pass
fi

echo "App Store screenshots"

# Which frames get the location grant, and whether it lands after the install
# that would otherwise discard it. The stubbed xcodebuild writes no result
# bundle, so every frame comes out "not shot", which also exercises the retry.
screenshots="$repository_root/Scripts/screenshots.sh"
# What the stubbed devicectl says of a Duo's two displays: whether the cover
# and the inner one are active, and which way up they are. An iPhone Duo's set
# opens the device before it is shot, so these cases need them too.
export OPENHIKES_DUO_POSE_SETTLE_SECONDS=1
export OPENHIKES_DUO_POSE_TURN_SECONDS=1
duo_displays() {
    printf '{"result":{"displays":[%s,%s]}}\n' \
        "{\"name\":\"LCD\",\"displayId\":1,\"primary\":true,\"active\":$1,\"currentOrientation\":\"$3\"}" \
        "{\"name\":\"LCD-1\",\"displayId\":3,\"primary\":false,\"active\":$2,\"currentOrientation\":\"$3\"}"
}
duo_displays false true rot90 > "$work/displays-sideways.json"
screens_dd="$work/screens-dd"
mkdir -p "$screens_dd/Build/Products/Debug-iphonesimulator/OpenHikes.app" "$work/screens-out"
export STUB_DEVICES="$work/devices-two-booted.txt"

# The line of the first recorded call containing `needle`, or 0.
call_line() {
    local line
    line="$(printf '%s\n' "$calls" | grep -nF -- "$1" | head -1 | cut -d: -f1)"
    printf '%s\n' "${line:-0}"
}

run_script "screenshots refuses a frame it does not know, before touching a device" \
    "$screenshots" --frame 12 --device "$pro_udid"
if expect_status 2 \
    && expect_contains "$output" "Unknown frame: 12" "the error" \
    && expect_absent "$calls" "simctl erase" "the recorded calls"; then
    pass
fi

# The next option is not a value.
run_script "screenshots needs a value with --output" \
    "$screenshots" --output --no-photos
if expect_status 2 && expect_contains "$output" "Missing value for --output" "the error"; then
    if [[ -z "$calls" ]]; then pass; else fail "called something first" "$calls"; fi
fi

run_script "watch-screenshots needs a value with --output" \
    "$repository_root/Scripts/watch-screenshots.sh" --output --no-pair
if expect_status 2 && expect_contains "$output" "Missing value for --output" "the error"; then
    if [[ -z "$calls" ]]; then pass; else fail "called something first" "$calls"; fi
fi

run_script "screenshots grants location to a location frame, after the install" \
    "$screenshots" --frame 3 --no-photos --no-retry --device "$pro_udid" \
    --derived-data "$screens_dd" --output "$work/screens-out"
install_at="$(call_line "simctl install $pro_udid")"
grant_at="$(call_line "simctl privacy $pro_udid grant location-always")"
test_at="$(call_line "xcodebuild test-without-building")"
if expect_status 1 \
    && expect_contains "$output" "FAILED — not shot: 03" "the output" \
    && expect_contains "$calls" "simctl ui $pro_udid appearance dark" "the recorded calls" \
    && expect_contains "$calls" "-only-testing:OpenHikesUITests/ScreenshotUITests/testCapturesNearbyTrails" \
        "the recorded calls" \
    && expect_absent "$calls" "reset location" "the recorded calls"; then
    if (( install_at > 0 && install_at < grant_at && grant_at < test_at )); then
        pass
    else
        fail "expected install, then grant, then test — got lines $install_at, $grant_at, $test_at" "$calls"
    fi
fi

run_script "screenshots shoots map frames without location, and retries only what did not come out" \
    "$screenshots" --frame 5 --frame 3 --no-photos --device "$pro_udid" \
    --derived-data "$screens_dd" --output "$work/screens-out"
reset_at="$(call_line "simctl privacy $pro_udid reset location")"
plain_at="$(call_line "testCapturesChoosingTheMap")"
grant_at="$(call_line "simctl privacy $pro_udid grant location-always")"
located_at="$(call_line "testCapturesNearbyTrails")"
runs="$(printf '%s\n' "$calls" | grep -c "xcodebuild test-without-building" || true)"
if expect_status 1 \
    && expect_contains "$output" "not shot: 05 03 — retrying those once" "the output" \
    && expect_contains "$calls" "simctl ui $pro_udid appearance dark" "the recorded calls"; then
    if (( reset_at > 0 && reset_at < plain_at && plain_at < grant_at && grant_at < located_at )) \
        && [[ "$runs" == 4 ]]; then
        pass
    else
        fail "expected reset, map frame, grant, location frame, and four runs — got lines" \
            "$reset_at $plain_at $grant_at $located_at, $runs run(s)"
    fi
fi

run_script "screenshots skips the library frames when there is no library" \
    "$screenshots" --frame 1 --no-photos --device "$pro_udid" \
    --derived-data "$screens_dd" --output "$work/screens-out"
if expect_status 0 \
    && expect_contains "$output" "nothing left to shoot" "the output" \
    && expect_absent "$calls" "xcodebuild" "the recorded calls"; then
    pass
fi

run_script "screenshots refuses unsupported dimensions before preparing or building" \
    "$screenshots" --frame 3 --device-type 'iPhone 18 Pro'
if expect_status 2 \
    && expect_contains "$output" "Unsupported screenshot device type" "the error" \
    && expect_absent "$calls" "simctl" "the recorded calls" \
    && expect_absent "$calls" "xcodebuild" "the recorded calls"; then
    pass
fi

screens_prepared="$work/devices-screens-prepared.txt"
screens_template_udid="EEEEEEEE-EEEE-EEEE-EEEE-EEEEEEEEEEEE"
cat > "$screens_prepared" <<EOF
== Devices ==
-- iOS 27.0 --
    OpenHikes Pool 1 ($pro_udid) (Booted)
    OpenHikes Template (iPhone 18 Pro Max, iOS 27.0) ($screens_template_udid) (Shutdown)
EOF
mkdir -p "$OPENHIKES_SIM_POOL_DIR" "$OPENHIKES_SIM_DEVICES_DIR/$pro_udid"
printf 'owner=screenshot-tests\npid=\nstarted=\nclaimed=0\n' > "$OPENHIKES_SIM_POOL_DIR/$pro_udid.claim"
printf '{"deviceType":"com.apple.CoreSimulator.SimDeviceType.iPhone-18-Pro-Max"}' \
    > "$OPENHIKES_SIM_DEVICES_DIR/$pro_udid/device.plist"
export STUB_DEVICES="$screens_prepared"

run_script "screenshots uses an acquired pool device without erasing it" \
    "$screenshots" --frame 5 --no-photos --no-retry --prepared-device "$pro_udid" \
    --pool-owner screenshot-tests --derived-data "$screens_dd" --output "$work/screens-out"
if expect_status 1 \
    && expect_contains "$calls" "simctl bootstatus $pro_udid -b" "the recorded calls" \
    && expect_contains "$calls" "simctl ui $pro_udid appearance dark" "the recorded calls" \
    && expect_contains "$calls" "-skipPackagePluginValidation" "the recorded calls" \
    && expect_absent "$calls" "simctl erase" "the recorded calls" \
    && expect_absent "$calls" "simctl shutdown" "the recorded calls" \
    && expect_absent "$calls" "simctl clone" "the recorded calls"; then
    pass
fi

run_script "screenshots refuses a template as a prepared device" \
    "$screenshots" --prepared-device "$screens_template_udid" --pool-owner screenshot-tests
if expect_status 2 \
    && expect_contains "$output" "is not a device in the" "the error" \
    && expect_absent "$calls" "simctl bootstatus" "the recorded calls"; then pass; fi

# One English set serves the listing in every language, so the locale is pinned.
run_script "screenshots pins the simulator and the runner to English" \
    "$screenshots" --frame 5 --no-photos --no-retry --prepared-device "$pro_udid" \
    --pool-owner screenshot-tests --derived-data "$screens_dd" --output "$work/screens-out"
if expect_status 1 \
    && expect_contains "$calls" "AppleLocale -string en_IE" "the recorded calls" \
    && expect_contains "$calls" "AppleLanguages -array en-IE" "the recorded calls" \
    && expect_contains "$calls" "-testLanguage en -testRegion IE" "the recorded calls"; then pass; fi

run_script "screenshots refuses an unknown option before preparing or building" \
    "$screenshots" --frame 5 --no-photos --no-retry --prepared-device "$pro_udid" \
    --pool-owner screenshot-tests --not-a-real-option --derived-data "$screens_dd" --output "$work/screens-out"
if expect_status 2 \
    && expect_contains "$output" "Unknown option: --not-a-real-option" "the error" \
    && expect_absent "$calls" "simctl" "the recorded calls" \
    && expect_absent "$calls" "xcodebuild" "the recorded calls"; then pass; fi

run_script "screenshots refuses another owner's prepared device" \
    "$screenshots" --prepared-device "$pro_udid" --pool-owner another-session
if expect_status 2 \
    && expect_contains "$output" "needs an active pool claim" "the error" \
    && expect_absent "$calls" "simctl bootstatus" "the recorded calls"; then pass; fi

run_script "screenshots refuses a prepared device with the wrong type" \
    "$screenshots" --prepared-device "$pro_udid" --device-type 'iPhone Duo' --pool-owner screenshot-tests
if expect_status 2 \
    && expect_contains "$output" "expected iPhone Duo" "the error" \
    && expect_absent "$calls" "simctl bootstatus" "the recorded calls"; then pass; fi

# A pool iPad's identifier is not its name with dashes: simctl calls an
# `iPad Pro 13-inch (M5)` `iPad-Pro-13-inch-M5-12GB`.
printf '{"deviceType":"com.apple.CoreSimulator.SimDeviceType.iPad-Pro-13-inch-M5-12GB"}' \
    > "$OPENHIKES_SIM_DEVICES_DIR/$pro_udid/device.plist"
run_script "screenshots takes a pool iPad, whose type identifier is not its name" \
    "$screenshots" --frame 5 --no-photos --no-retry --prepared-device "$pro_udid" \
    --device-type 'iPad Pro 13-inch (M5)' --pool-owner screenshot-tests \
    --derived-data "$screens_dd" --output "$work/screens-out"
if expect_status 1 \
    && expect_absent "$output" "expected iPad Pro 13-inch (M5)" "the output" \
    && expect_contains "$calls" "simctl bootstatus $pro_udid -b" "the recorded calls"; then pass; fi

printf '{"deviceType":"com.apple.CoreSimulator.SimDeviceType.iPad-Pro-13-inch-M5-16GB"}' \
    > "$OPENHIKES_SIM_DEVICES_DIR/$pro_udid/device.plist"
run_script "screenshots refuses the 16 GB iPad for the one whose name it begins with" \
    "$screenshots" --prepared-device "$pro_udid" --device-type 'iPad Pro 13-inch (M5)' \
    --pool-owner screenshot-tests
if expect_status 2 \
    && expect_contains "$output" "expected iPad Pro 13-inch (M5)" "the error" \
    && expect_absent "$calls" "simctl bootstatus" "the recorded calls"; then pass; fi
printf '{"deviceType":"com.apple.CoreSimulator.SimDeviceType.iPhone-18-Pro-Max"}' \
    > "$OPENHIKES_SIM_DEVICES_DIR/$pro_udid/device.plist"

STUB_DEVICE_TYPES=/dev/null \
    run_script "screenshots refuses a prepared device when simctl names no such device type" \
    "$screenshots" --prepared-device "$pro_udid" --pool-owner screenshot-tests
if expect_status 2 \
    && expect_contains "$output" "no device type named iPhone 18 Pro Max" "the error" \
    && expect_absent "$calls" "simctl bootstatus" "the recorded calls"; then pass; fi

printf 'owner=screenshot-tests\nreleased=1\n' > "$OPENHIKES_SIM_POOL_DIR/$pro_udid.claim"
run_script "screenshots refuses a released pool claim" \
    "$screenshots" --prepared-device "$pro_udid" --pool-owner screenshot-tests
if expect_status 2 \
    && expect_contains "$output" "needs an active pool claim" "the error" \
    && expect_absent "$calls" "simctl bootstatus" "the recorded calls"; then pass; fi
printf 'owner=screenshot-tests\npid=\nstarted=\nclaimed=0\n' > "$OPENHIKES_SIM_POOL_DIR/$pro_udid.claim"

run_script "screenshots refuses a prepared device that is not a UDID" \
    "$screenshots" --prepared-device 'OpenHikes Pool 1'
if expect_status 2 \
    && expect_contains "$output" "--prepared-device needs a pool device’s UDID" "the error"; then
    pass
fi

run_script "screenshots refuses an unavailable prepared device before changing a simulator" \
    "$screenshots" --prepared-device FFFFFFFF-FFFF-FFFF-FFFF-FFFFFFFFFFFF
if expect_status 2 \
    && expect_contains "$output" "No available prepared iOS simulator" "the error" \
    && expect_absent "$calls" "simctl bootstatus" "the recorded calls" \
    && expect_absent "$calls" "simctl erase" "the recorded calls"; then
    pass
fi

run_script "screenshots selects a repeated frame only once" \
    "$screenshots" --frame 5 --frame 05 --no-photos --no-retry --prepared-device "$pro_udid" \
    --pool-owner screenshot-tests --derived-data "$screens_dd" --output "$work/screens-out"
selections="$(printf '%s\n' "$calls" | grep -o 'only-testing:OpenHikesUITests/ScreenshotUITests/testCapturesChoosingTheMap' \
    | wc -l | tr -d ' ')"
if expect_status 1; then
    if [[ "$selections" == 1 ]]; then pass; else fail "selected the repeated frame $selections times" "$calls"; fi
fi

STUB_XCODEBUILD_TEST_STATUS=65 \
    run_script "screenshots rejects a failed process even when its summary says passed" \
    "$screenshots" --frame 5 --no-photos --no-retry --prepared-device "$pro_udid" \
    --pool-owner screenshot-tests --derived-data "$screens_dd" --output "$work/screens-out"
if expect_status 1 \
    && expect_contains "$output" "failed (xcodebuild 65, log 0)" "the error" \
    && expect_absent "$calls" "xcresulttool export attachments" "the recorded calls"; then
    pass
fi
export STUB_DEVICES="$work/devices-two-booted.txt"

# A device named rather than given by UDID starts clean as a clone of a settled
# template instead of an erase. The template does not exist yet, so the run
# settles one first.
screens_old="C0000000-0000-4000-8000-000000000001"
screens_template="C0000000-0000-4000-8000-000000000002"
screens_clone="C0000000-0000-4000-8000-000000000003"
screens_made="C0000000-0000-4000-8000-000000000005"
cat > "$work/devices-screens.txt" <<EOF
== Devices ==
-- iOS 27.0 --
    OpenHikes Screenshots Test ($screens_old) (Shutdown)
EOF
asset_jobs_table "$screens_template" 0
STUB_DEVICES="$work/devices-screens.txt" \
STUB_CREATED_UDID="$screens_template" STUB_CLONED_UDID="$screens_clone" \
    run_script "screenshots starts a named device clean as a clone of its template" \
    "$screenshots" --frame 1 --no-photos --device "OpenHikes Screenshots Test" \
    --derived-data "$screens_dd" --output "$work/screens-out"
template_name="OpenHikes Template (iPhone 18 Pro Max, iOS 27.0)"
if expect_status 0 \
    && expect_contains "$calls" \
        "simctl create $template_name iPhone 18 Pro Max com.apple.CoreSimulator.SimRuntime.iOS-27-0" \
        "the recorded calls" \
    && expect_contains "$calls" "simctl clone $screens_template OpenHikes Screenshots Test (replacing)" \
        "the recorded calls" \
    && expect_contains "$calls" "simctl delete $screens_old" "the recorded calls" \
    && expect_contains "$calls" "simctl rename $screens_clone OpenHikes Screenshots Test" "the recorded calls" \
    && expect_contains "$calls" "simctl ui $screens_clone appearance dark" "the recorded calls" \
    && expect_contains "$output" "Simulator: OpenHikes Screenshots Test ($screens_clone)" "the output" \
    && expect_absent "$calls" "simctl erase" "the recorded calls"; then
    pass
fi

# A clone that was never made leaves the device where it was, to be erased.
cat > "$work/devices-screens.txt" <<EOF
== Devices ==
-- iOS 27.0 --
    $template_name ($screens_template) (Shutdown)
    OpenHikes Screenshots Test ($screens_old) (Shutdown)
EOF
STUB_DEVICES="$work/devices-screens.txt" STUB_CREATED_UDID="$screens_made" \
    run_script "screenshots erases its device when it cannot be cloned" \
    "$screenshots" --frame 1 --no-photos --device "OpenHikes Screenshots Test" \
    --derived-data "$screens_dd" --output "$work/screens-out"
if expect_status 0 \
    && expect_contains "$calls" "simctl erase $screens_old" "the recorded calls" \
    && expect_absent "$calls" "simctl create" "the recorded calls"; then
    pass
fi

# The rename is the last step, so the device the run started from is gone.
cat > "$work/devices-screens.txt" <<EOF
== Devices ==
-- iOS 27.0 --
    $template_name ($screens_template) (Shutdown)
    OpenHikes Screenshots Test ($screens_old) (Shutdown)
EOF
STUB_DEVICES="$work/devices-screens.txt" STUB_RENAME_FAILS=1 \
STUB_CREATED_UDID="$screens_made" STUB_CLONED_UDID="$screens_clone" \
    run_script "screenshots makes its device again when its clone cannot take the name" \
    "$screenshots" --frame 1 --no-photos --device "OpenHikes Screenshots Test" \
    --derived-data "$screens_dd" --output "$work/screens-out"
if expect_status 0 \
    && expect_contains "$calls" "simctl delete $screens_clone" "the recorded calls" \
    && expect_contains "$output" "Simulator: OpenHikes Screenshots Test ($screens_made)" "the output" \
    && expect_absent "$calls" "simctl erase" "the recorded calls"; then
    pass
fi

# Xcode 27.1's iOS 27.1 runtime runs the iPhone Duo and nothing else, so each
# device type gets the newest runtime that lists it, not the newest there is.
cat > "$work/runtimes-duo.json" <<'EOF'
{"runtimes":[{"identifier":"com.apple.CoreSimulator.SimRuntime.iOS-27-0","supportedDeviceTypes":[{"name":"iPhone 18 Pro"},{"name":"iPhone 18 Pro Max"}]},{"identifier":"com.apple.CoreSimulator.SimRuntime.iOS-27-1","supportedDeviceTypes":[{"name":"iPhone Duo"}]},{"identifier":"com.apple.CoreSimulator.SimRuntime.watchOS-27-0","supportedDeviceTypes":[{"name":"Apple Watch Ultra 4 (49mm)"}]}]}
EOF
cat > "$work/devices-screens.txt" <<EOF
== Devices ==
-- iOS 27.0 --
    OpenHikes Screenshots Test ($screens_old) (Shutdown)
EOF
rm -rf "$OPENHIKES_SIM_TEMPLATE_DIR"
STUB_RUNTIMES="$work/runtimes-duo.json" STUB_DEVICES="$work/devices-screens.txt" \
STUB_CREATED_UDID="$screens_template" STUB_CLONED_UDID="$screens_clone" \
    run_script "screenshots builds its template on the newest runtime that runs the device" \
    "$screenshots" --frame 1 --no-photos --device "OpenHikes Screenshots Test" \
    --derived-data "$screens_dd" --output "$work/screens-out"
if expect_status 0 \
    && expect_contains "$calls" \
        "simctl create $template_name iPhone 18 Pro Max com.apple.CoreSimulator.SimRuntime.iOS-27-0" \
        "the recorded calls" \
    && expect_absent "$calls" "iOS-27-1" "the recorded calls"; then
    pass
fi

# An iPhone Duo's set opens the device, and Scripts/duo-pose.sh opens only a
# booted one, so the clone is listed as it stands once the run has booted it.
cat > "$work/devices-screens.txt" <<EOF
== Devices ==
-- iOS 27.1 --
    OpenHikes Screenshots Test ($screens_old) (Shutdown)
EOF
rm -rf "$OPENHIKES_SIM_TEMPLATE_DIR"
STUB_RUNTIMES="$work/runtimes-duo.json" STUB_DEVICES="$work/devices-screens.txt" \
STUB_CREATED_UDID="$screens_template" STUB_CLONED_UDID="$screens_clone" STUB_CLONED_STATE=Booted \
STUB_DISPLAYS="$work/displays-sideways.json" \
    run_script "screenshots builds an iPhone Duo's template on the runtime that runs one" \
    "$screenshots" --frame 1 --no-photos --device "OpenHikes Screenshots Test" \
    --device-type "iPhone Duo" --derived-data "$screens_dd" --output "$work/screens-out"
if expect_status 0 \
    && expect_contains "$calls" \
        "simctl create OpenHikes Template (iPhone Duo, iOS 27.1) iPhone Duo com.apple.CoreSimulator.SimRuntime.iOS-27-1" \
        "the recorded calls" \
    && expect_contains "$output" "open, the inner display showing, landscape" "the output"; then
    pass
fi

# Each device type's set claims a simulator of its own when --device names
# none, so one type's run never replaces the device another's is on.
screens_duo="C0000000-0000-4000-8000-000000000004"
cat > "$work/devices-screens.txt" <<EOF
== Devices ==
-- iOS 27.1 --
    OpenHikes Screenshots ($screens_old) (Shutdown)
    OpenHikes Screenshots Duo ($screens_duo) (Shutdown)
EOF
rm -rf "$OPENHIKES_SIM_TEMPLATE_DIR"
STUB_RUNTIMES="$work/runtimes-duo.json" STUB_DEVICES="$work/devices-screens.txt" \
STUB_CREATED_UDID="$screens_template" STUB_CLONED_UDID="$screens_clone" STUB_CLONED_STATE=Booted \
STUB_DISPLAYS="$work/displays-sideways.json" \
    run_script "screenshots claims the iPhone Duo's own simulator when none is named" \
    "$screenshots" --frame 1 --no-photos --device-type "iPhone Duo" \
    --derived-data "$screens_dd" --output "$work/screens-out"
if expect_status 0 \
    && expect_contains "$calls" "simctl delete $screens_duo" "the recorded calls" \
    && expect_contains "$calls" "simctl rename $screens_clone OpenHikes Screenshots Duo" "the recorded calls" \
    && expect_contains "$output" "Simulator: OpenHikes Screenshots Duo ($screens_clone)" "the output" \
    && expect_absent "$calls" "simctl delete $screens_old" "the recorded calls"; then
    pass
fi

# See *The iPad* at the top of Scripts/lib/screenshots.sh.
run_script "screenshots shoots an iPad upright, into a set named for the device alone" \
    "$screenshots" --frame 5 --no-photos --no-retry --device "$pro_udid" \
    --device-type 'iPad Pro 13-inch (M5)' --derived-data "$screens_dd" --output "$work/screens-out"
if expect_status 1 \
    && expect_contains "$calls" "xcodebuild test-without-building" "the recorded calls" \
    && expect_contains "$output" "ipad_pro_13_inch_m5_en_ie_$screenshot_test_date" "the output" \
    && expect_absent "$calls" "hinge -d" "the recorded calls"; then
    pass
fi

# The stubbed devicectl lists no displays unless a case gives it some, which is
# what a phone looks like to Scripts/duo-pose.sh — and a Duo that cannot be
# opened must stop the run before a set is shot on the wrong display.
run_script "screenshots stops before building when the device cannot be opened" \
    "$screenshots" --frame 5 --device-type "iPhone Duo" --no-photos --device "$pro_udid" \
    --derived-data "$screens_dd" --output "$work/screens-out"
if expect_status 1 \
    && expect_contains "$output" "it is not an iPhone Duo" "the output" \
    && expect_absent "$calls" "xcodebuild" "the recorded calls"; then
    pass
fi

echo
echo "iPhone Duo pose"

# Scripts/duo-pose.sh reads the display state back: a fold that did not happen
# must be an error, and say whether the angle or the display failed.
duo_pose="$repository_root/Scripts/duo-pose.sh"
export STUB_DEVICES="$work/devices-two-booted.txt"

run_script "duo-pose refuses to guess a device" "$duo_pose" open
if expect_status 2 && expect_contains "$output" "--device is required" "the error"; then
    pass
fi

run_script "duo-pose needs a value with --device" \
    "$duo_pose" open --device --orientation landscape
if expect_status 2 && expect_contains "$output" "Missing value for --device" "the error"; then
    if [[ -z "$calls" ]]; then pass; else fail "called something first" "$calls"; fi
fi

run_script "duo-pose refuses an orientation it does not know" \
    "$duo_pose" open --device "$pro_udid" --orientation sideways
if expect_status 2 \
    && expect_contains "$output" "Unknown orientation: sideways" "the error" \
    && expect_absent "$calls" "hinge -d" "the recorded calls"; then
    pass
fi

run_script "duo-pose refuses a device with one display" "$duo_pose" open --device "$pro_udid"
if expect_status 1 \
    && expect_contains "$output" "it is not an iPhone Duo" "the error" \
    && expect_absent "$calls" "hinge -d" "the recorded calls"; then
    pass
fi

duo_displays false true rot0 > "$work/displays-open.json"
STUB_DISPLAYS="$work/displays-open.json" \
    run_script "duo-pose opens the hinge to 180° and reads the inner display back" \
    "$duo_pose" open --device "$pro_udid"
if expect_status 0 \
    && expect_contains "$calls" "hinge -d $pro_udid -t 1 set 180" "the recorded calls" \
    && expect_absent "$calls" " orient " "the recorded calls" \
    && expect_absent "$output" "could not confirm" "the output" \
    && expect_contains "$output" "open, the inner display showing, portrait" "the output"; then
    pass
fi

# A post that does not take is tried again by way of half-open, which is a
# change from any angle; only when that does not take either is it an error.
# hinge confirmed every angle, so the error blames the display, not the event.
duo_displays true false rot0 > "$work/displays-closed.json"
STUB_DISPLAYS="$work/displays-closed.json" \
    run_script "duo-pose tries half-open, then says the simulator stopped following the hinge" \
    "$duo_pose" open --device "$pro_udid"
unfolds="$(printf '%s\n' "$calls" | grep -c "set 180" || true)"
if expect_status 1 \
    && expect_contains "$output" "The hinge reached 180°, but the inner display did not become active" \
        "the error" \
    && expect_contains "$output" "stopped following the hinge" "the error"; then
    if [[ "$unfolds" == 2 && "$(call_line "set 90")" -gt "$(call_line "set 180")" ]]; then
        pass
    else
        fail "expected 180°, then 90°, then 180° again" "$calls"
    fi
fi

# An angle hinge could not set, and a display that never changed: the event is
# what failed, so the error carries hinge's own word and says where a newer
# hinge would come from, rather than blaming the simulator.
STUB_HINGE_ANGLE_FAILS=1 STUB_DISPLAYS="$work/displays-closed.json" \
    run_script "duo-pose blames the event when the angle never arrives" \
    "$duo_pose" open --device "$pro_udid"
if expect_status 1 \
    && expect_contains "$output" "hinge failed to set the angle to 180°" "the error" \
    && expect_contains "$output" "did not reach 180.0" "the error" \
    && expect_contains "$output" "brew upgrade hinge" "the error" \
    && expect_absent "$output" "stopped following" "the error"; then
    pass
fi

# The other way round, as when only hinge's reading of the angle breaks. hinge
# posts nothing where CoreMotion cannot report, so the angle goes out once more
# unconfirmed; the display took over, and a frame is shot on the display, so
# the pose stands — with a word about the angle.
STUB_HINGE_ANGLE_FAILS=1 STUB_DISPLAYS="$work/displays-open.json" \
    run_script "duo-pose takes a fold the display shows, warning that the angle went unconfirmed" \
    "$duo_pose" open --device "$pro_udid"
if expect_status 0 \
    && expect_contains "$calls" "hinge -d $pro_udid -t 0 set 180" "the recorded calls" \
    && expect_contains "$output" "could not confirm the angle" "the warning" \
    && expect_contains "$output" "did not reach 180.0" "the warning" \
    && expect_contains "$output" "open, the inner display showing, portrait" "the output"; then
    pass
fi

# Without hinge a Duo cannot be opened, and the error says what to install.
OPENHIKES_HINGE="$work/no-hinge" STUB_DISPLAYS="$work/displays-closed.json" \
    run_script "duo-pose says what to install when it has to open a Duo without hinge" \
    "$duo_pose" open --device "$pro_udid"
if expect_status 1 \
    && expect_contains "$output" "cannot be opened: hinge is not installed" "the error" \
    && expect_contains "$output" "brew install artemnovichkov/tap/hinge" "the error" \
    && expect_absent "$calls" "hinge -" "the recorded calls"; then
    pass
fi

# A simulator boots closed, so a closed pose needs no fold: without hinge it is
# read back, and holds when the cover is already showing, upright.
OPENHIKES_HINGE="$work/no-hinge" STUB_DISPLAYS="$work/displays-closed.json" \
    run_script "duo-pose reads a closed Duo back without hinge" \
    "$duo_pose" closed --device "$pro_udid"
if expect_status 0 \
    && expect_contains "$output" "closed, the cover display showing, portrait" "the output"; then
    pass
fi

OPENHIKES_HINGE="$work/no-hinge" STUB_DISPLAYS="$work/displays-open.json" \
    run_script "duo-pose says what to install when a closed pose needs a fold after all" \
    "$duo_pose" closed --device "$pro_udid"
if expect_status 1 \
    && expect_contains "$output" "The cover display is not active, and closing the Duo needs hinge" \
        "the error" \
    && expect_contains "$output" "brew install artemnovichkov/tap/hinge" "the error"; then
    pass
fi

# Open, but on its side: every device orientation is tried, and the run fails
# when none of them stands the interface upright, rather than reporting the
# pose it asked for.
STUB_DISPLAYS="$work/displays-sideways.json" \
    run_script "duo-pose fails when the display never turns the way it was asked" \
    "$duo_pose" open --device "$pro_udid"
turns="$(printf '%s\n' "$calls" | grep -c " orient " || true)"
if expect_status 1 \
    && expect_contains "$output" "The inner display did not turn to portrait" "the error"; then
    if [[ "$turns" == 4 ]]; then
        pass
    else
        fail "expected every device orientation to be tried once — got $turns" "$calls"
    fi
fi

# The same state is the pose asked for when landscape is: the inner display
# opens on its side, so nothing is turned.
STUB_DISPLAYS="$work/displays-sideways.json" \
    run_script "duo-pose takes the inner display in landscape the way it opens" \
    "$duo_pose" open --device "$pro_udid" --orientation landscape
if expect_status 0 \
    && expect_absent "$calls" " orient " "the recorded calls" \
    && expect_contains "$output" "open, the inner display showing, landscape" "the output"; then
    pass
fi

# Open and upright, where the set is shot on its side: the orientation has
# to reach Scripts/duo-pose.sh, whose read-back then stops the run before it
# builds, rather than a landscape set coming out upright.
STUB_DISPLAYS="$work/displays-open.json" \
    run_script "screenshots opens the Duo on its side, and stops when it does not turn" \
    "$screenshots" --frame 5 --device-type "iPhone Duo" --no-photos --device "$pro_udid" \
    --derived-data "$screens_dd" --output "$work/screens-out"
if expect_status 1 \
    && expect_contains "$output" "The inner display did not turn to landscape" "the output" \
    && expect_absent "$calls" "xcodebuild" "the recorded calls"; then
    pass
fi

# Opening needs hinge, and a machine without it skips the Duo's set: saying
# so, and before a device is erased or anything is built.
OPENHIKES_HINGE="$work/no-hinge" \
    run_script "screenshots skips the Duo's set without hinge, before touching a device" \
    "$screenshots" --frame 5 --device-type "iPhone Duo" --no-photos --device "$pro_udid" \
    --derived-data "$screens_dd" --output "$work/screens-out"
if expect_status 0 \
    && expect_contains "$output" "skipped, the open iPhone Duo needs hinge: hinge is not installed" \
        "the output" \
    && expect_absent "$calls" "simctl erase" "the recorded calls" \
    && expect_absent "$calls" "simctl create" "the recorded calls" \
    && expect_absent "$calls" "xcodebuild" "the recorded calls"; then
    pass
fi
unset OPENHIKES_DUO_POSE_SETTLE_SECONDS OPENHIKES_DUO_POSE_TURN_SECONDS

echo
echo "App Store frame fitting"

# Scripts/lib/fit-screenshot.swift rewrites every frame the screenshot scripts
# export. A landscape capture is stored as its display's portrait pixels with
# an EXIF orientation, and a frame written back without turning it would lie
# on its side wherever the tag is not read. The fixtures are white with their
# first stored pixel red, so where that pixel ends up says which way a frame
# was turned; the probe reads stored pixels and never applies a tag.
frame_fitter="$repository_root/Scripts/lib/fit-screenshot.swift"
fit_work="$work/fit"
mkdir -p "$fit_work"
cat > "$fit_work/make.swift" <<'SWIFT'
import AppKit
import ImageIO
import UniformTypeIdentifiers

// `<name>:<width>x<height>:<EXIF orientation>`, written into the first argument.
let directory = URL(fileURLWithPath: CommandLine.arguments[1])
let space = CGColorSpace(name: CGColorSpace.sRGB)!
for spec in CommandLine.arguments.dropFirst(2) {
    let parts = spec.split(separator: ":")
    let size = parts[1].split(separator: "x").compactMap { Int($0) }
    let orientation = Int(parts[2])!
    let context = CGContext(
        data: nil, width: size[0], height: size[1], bitsPerComponent: 8, bytesPerRow: 0,
        space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
    )!
    context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: size[0], height: size[1]))
    context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
    context.fill(CGRect(x: 0, y: size[1] - 1, width: 1, height: 1))
    let url = directory.appendingPathComponent("\(parts[0]).png")
    let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    let properties: [String: Any] = orientation == 1 ? [:] : [kCGImagePropertyOrientation as String: orientation]
    CGImageDestinationAddImage(destination, context.makeImage()!, properties as CFDictionary)
    guard CGImageDestinationFinalize(destination) else { fatalError("cannot write \(url.path)") }
}
SWIFT
cat > "$fit_work/probe.swift" <<'SWIFT'
import AppKit
import ImageIO

// `<file> <width>x<height> <orientation or none> <corners>`: the stored pixels,
// each corner R where it is red, clockwise from the top left.
for path in CommandLine.arguments.dropFirst() {
    let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil)!
    let image = CGImageSourceCreateImageAtIndex(source, 0, nil)!
    let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] ?? [:]
    let orientation = (properties[kCGImagePropertyOrientation as String] as? Int).map(String.init) ?? "none"
    let width = image.width
    let height = image.height
    let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
    )!
    context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    let pixels = context.data!.assumingMemoryBound(to: UInt8.self)
    let corners = [(0, 0), (width - 1, 0), (width - 1, height - 1), (0, height - 1)].map { x, y in
        let offset = (y * width + x) * 4
        return pixels[offset] > 200 && pixels[offset + 1] < 60 ? "R" : "W"
    }
    print("\((path as NSString).lastPathComponent) \(width)x\(height) \(orientation) \(corners.joined())")
}
SWIFT
swift "$fit_work/make.swift" "$fit_work" right:3x5:6 left:3x5:8 \
    inner-landscape:2006x2852:6 inner-portrait:2006x2852:1 phone:1206x2622:1
for frame in right left inner-landscape inner-portrait phone; do
    cp "$fit_work/$frame.png" "$fit_work/$frame-before.png"
done
run_script "fit-screenshot turns a frame stored on its side upright, either way round, and drops the tag" \
    swift "$frame_fitter" 2007x2853 2853x2007 -- "$fit_work/right.png" "$fit_work/left.png" \
    "$fit_work/inner-landscape.png" "$fit_work/inner-portrait.png" "$fit_work/phone.png"
fit_status="$status"
fit_output="$output"
probe="$(swift "$fit_work/probe.swift" "$fit_work"/*.png)"
if expect_status 0 \
    && expect_contains "$probe" "right-before.png 3x5 6 RWWW" "the fixtures" \
    && expect_contains "$probe" "left-before.png 3x5 8 RWWW" "the fixtures" \
    && expect_contains "$probe" "right.png 5x3 none WRWW" "the fitted frames" \
    && expect_contains "$probe" "left.png 5x3 none WWWR" "the fitted frames"; then
    pass
fi

current="fit-screenshot turns a landscape capture of the open iPhone Duo upright, then fills the pixel it is short"
status="$fit_status"
if expect_status 0 \
    && expect_contains "$probe" "inner-landscape.png 2853x2007 none WRWW" "the fitted frames" \
    && expect_contains "$fit_output" "inner-landscape.png: 2006 × 2852 → 2853 × 2007, turned upright" "the output"; then
    pass
fi

current="fit-screenshot puts back the pixel a capture of the inner display is short"
if expect_contains "$probe" "inner-portrait.png 2007x2853 none RWWW" "the fitted frames"; then
    pass
fi

current="fit-screenshot leaves an upright frame of any other size as it was"
if expect_absent "$fit_output" "phone.png" "the output"; then
    if cmp -s "$fit_work/phone.png" "$fit_work/phone-before.png"; then
        pass
    else
        fail "phone.png was rewritten"
    fi
fi

run_script "screenshots accepts a fitted App Store frame" \
    bash -c 'source "$1"; fit_screenshot_frame "$2"' _ \
    "$repository_root/Scripts/lib/screenshots.sh" "$fit_work/inner-portrait.png"
if expect_status 0; then pass; fi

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

run_script "screenshots rejects a capture from a device with the wrong dimensions" \
    bash -c 'source "$1"; fit_screenshot_frame "$2"' _ \
    "$repository_root/Scripts/lib/screenshots.sh" "$fit_work/phone.png"
if expect_status 1 \
    && expect_contains "$output" "is not an App Store screenshot size" "the error"; then
    pass
fi

mkdir -p "$fit_work/pixel captures"
cp "$fit_work/inner-portrait.png" "$fit_work/pixel captures/frame.png"
run_script "screenshots reads dimensions when the image path contains pixel and spaces" \
    bash -c 'source "$1"; fit_screenshot_frame "$2"' _ \
    "$repository_root/Scripts/lib/screenshots.sh" "$fit_work/pixel captures/frame.png"
if expect_status 0; then pass; fi

screens_attachments="$work/screens-attachments"
mkdir -p "$screens_attachments"
cp "$fit_work/inner-portrait.png" "$screens_attachments/passed.png"
cp "$fit_work/inner-portrait.png" "$screens_attachments/failed.png"
cat > "$screens_attachments/manifest.json" <<'EOF'
[
  {"testIdentifier":"ScreenshotUITests/testCapturesNearbyTrails()","attachments":[
    {"exportedFileName":"passed.png","suggestedHumanReadableName":"03-nearby-trails_0_uuid.png"}]},
  {"testIdentifier":"ScreenshotUITests/testCapturesRecordingAHike()","attachments":[
    {"exportedFileName":"failed.png","suggestedHumanReadableName":"02-recording-a-hike_0_uuid.png"}]}
]
EOF
cat > "$work/screens-results.json" <<'EOF'
{"testNodes":[{"nodeType":"Test Plan","children":[{"nodeType":"Test Suite","children":[
  {"nodeType":"Test Case","nodeIdentifier":"ScreenshotUITests/testCapturesNearbyTrails()","result":"Passed"},
  {"nodeType":"Test Case","nodeIdentifier":"ScreenshotUITests/testCapturesRecordingAHike()","result":"Failed"}
]}]}]}
EOF
STUB_DEVICES="$screens_prepared" STUB_SCREENSHOT_RESULTS="$work/screens-results.json" \
STUB_SCREENSHOT_ATTACHMENTS="$screens_attachments" STUB_XCODEBUILD_TEST_STATUS=65 \
    run_script "screenshots keeps passing frames from a failing group and retries only the failed frame" \
    "$screenshots" --frame 3 --frame 2 --no-photos --prepared-device "$pro_udid" \
    --pool-owner screenshot-tests --derived-data "$screens_dd" --output "$work/screens-out"
passed_selections="$(printf '%s\n' "$calls" | grep -o 'only-testing:OpenHikesUITests/ScreenshotUITests/testCapturesNearbyTrails' \
    | wc -l | tr -d ' ')"
failed_selections="$(printf '%s\n' "$calls" | grep -o 'only-testing:OpenHikesUITests/ScreenshotUITests/testCapturesRecordingAHike' \
    | wc -l | tr -d ' ')"
if expect_status 1 \
    && expect_contains "$output" "FAILED — not shot: 02" "the output" \
    && expect_absent "$output" "not shot: 03" "the output"; then
    if [[ "$passed_selections" == 1 && "$failed_selections" == 2 \
        && -f "$work/screens-out/iphone_18_pro_max_en_ie_${screenshot_test_date}/03-nearby-trails.png" \
        && ! -f "$work/screens-out/iphone_18_pro_max_en_ie_${screenshot_test_date}/02-recording-a-hike.png" ]]; then
        pass
    else
        fail "expected one passing-frame selection and two failed-frame selections; got $passed_selections/$failed_selections" \
            "$output"
    fi
fi

STUB_SCREENSHOT_RESULTS="$work/screens-results.json" STUB_SCREENSHOT_ATTACHMENTS="$screens_attachments" \
    run_script "screenshots writes a frame under its own name, straight into its marked set" \
    "$screenshots" --frame 3 --no-photos --no-retry --device "$pro_udid" \
    --derived-data "$screens_dd" --output "$work/screens-out"
screens_set="$work/screens-out/iphone_18_pro_max_en_ie_${screenshot_test_date}"
if expect_status 0 \
    && expect_contains "$calls" "simctl ui $pro_udid appearance dark" "the recorded calls"; then
    if [[ -f "$screens_set/03-nearby-trails.png" && -f "$screens_set/.openhikes-screenshot-set" \
        && ! -e "$screens_set/dark" && ! -e "$screens_set/light" ]]; then
        pass
    else
        fail "expected the frame and the set's marker in one folder, with none inside it" "$output"
    fi
fi

# The first date query is before midnight; a second would be the next day.
cat > "$stub_bin/date" <<'STUB'
#!/usr/bin/env bash
if [[ -n "${STUB_SCREENSHOT_DATE_COUNTER:-}" && "$*" == '-u +%F' ]]; then
    count=0
    [[ ! -f "$STUB_SCREENSHOT_DATE_COUNTER" ]] || count="$(cat "$STUB_SCREENSHOT_DATE_COUNTER")"
    printf '%s\n' "$((count + 1))" > "$STUB_SCREENSHOT_DATE_COUNTER"
    if (( count == 0 )); then echo 2026-10-27; else echo 2026-10-28; fi
else
    exec /bin/date "$@"
fi
STUB
chmod +x "$stub_bin/date"
OPENHIKES_SCREENSHOT_DATE='' STUB_SCREENSHOT_DATE_COUNTER="$work/date-count" \
STUB_SCREENSHOT_RESULTS="$work/screens-results.json" STUB_SCREENSHOT_ATTACHMENTS="$screens_attachments" \
    run_script "a screenshot run asks the date once, and keeps it across UTC midnight" \
    "$screenshots" --frame 3 --no-photos --no-retry --device "$pro_udid" \
    --derived-data "$screens_dd" --output "$work/midnight-out"
midnight_set="$work/midnight-out/iphone_18_pro_max_en_ie_2026_10_27"
if expect_status 0; then
    if [[ "$(cat "$work/date-count")" == 1 && -f "$midnight_set/03-nearby-trails.png" ]]; then pass
    else fail "expected one UTC date query and the frame under that date" "$output"; fi
fi

# Capture destinations may also hold photographs and other personal files.
# Planning is read-only; preparation removes only the requested frame numbers.
screens_output="$work/raw-captures"
mkdir -p "$screens_output/old-set"
screens_output="$(cd "$screens_output" && pwd -P)"
touch "$screens_output/summary.png" "$screens_output/old-set/old.png"
run_script "screenshot path planning preserves unrelated files and creates no capture directory" \
    bash -c 'source "$1"; repository_root="$2"; screenshot_output_directory "$3" "iPhone Duo" en_IE' _ \
    "$repository_root/Scripts/lib/screenshot-output.sh" "$repository_root" "$screens_output"
duo_set="$screens_output/iphone_duo_en_ie_${screenshot_test_date}"
if expect_status 0; then
    if [[ "$output" == "$duo_set" && ! -e "$output" \
        && -f "$screens_output/summary.png" && -f "$screens_output/old-set/old.png" ]]; then pass
    else fail "path planning changed existing output" "$output"; fi
fi
mkdir -p "$duo_set"
touch "$duo_set/01-current.png" "$duo_set/02-current.png" \
    "$duo_set/03-stale.png" "$duo_set/notes.txt"
run_script "targeted screenshot preparation replaces its frame and keeps the rest of the batch" \
    bash -c 'source "$1"; screenshot_prepare_output "$2" "$3" false 03' _ \
    "$repository_root/Scripts/lib/screenshot-output.sh" "$screens_output" "$duo_set"
if expect_status 0; then
    if [[ -f "$duo_set/01-current.png" && -f "$duo_set/02-current.png" \
        && -f "$duo_set/notes.txt" && ! -e "$duo_set/03-stale.png" ]]; then pass
    else fail "targeted preparation changed other frames or personal files"; fi
fi
run_script "screenshot paths keep each device's set in its own directory" \
    bash -c 'source "$1"; repository_root="$2"; screenshot_output_directory "$3" "iPhone 18 Pro Max" en_IE' _ \
    "$repository_root/Scripts/lib/screenshot-output.sh" "$repository_root" "$screens_output"
if expect_status 0; then
    if [[ "$output" == "$screens_output/iphone_18_pro_max_en_ie_${screenshot_test_date}" \
        && -f "$duo_set/01-current.png" ]]; then pass
    else fail "expected a separate directory for the phone with the Duo's frame preserved" "$output"; fi
fi
run_script "explicit screenshot cleanup removes marked sets and preserves unowned output" \
    bash -c 'source "$1"; screenshot_prepare_output "$2" "$2/iphone_en_ie_2026_10_28" true 01' _ \
    "$repository_root/Scripts/lib/screenshot-output.sh" "$screens_output"
if expect_status 0; then
    if [[ ! -e "$duo_set" && -f "$screens_output/summary.png" \
        && -f "$screens_output/old-set/old.png" ]]; then pass
    else fail "explicit cleanup removed unowned output or left a marked set"; fi
fi
# Recreate an input for the following refusal checks.
mkdir -p "$duo_set"
touch "$duo_set/01-current.png"
fake_checkout="$work/output-safety-checkout"
mkdir -p "$fake_checkout/Screenshots/Photos"
touch "$fake_checkout/keep" "$fake_checkout/Screenshots/Photos/keep.jpg"
for unsafe in / // "$HOME" "$fake_checkout" "$fake_checkout/Screenshots/Photos" "$work"; do
    run_script "screenshot output refuses root, home, a checkout, its inputs and its parent" \
        bash -c 'source "$1"; repository_root="$2"; screenshot_output_directory "$3" iPhone en_IE' _ \
        "$repository_root/Scripts/lib/screenshot-output.sh" "$fake_checkout" "$unsafe"
    if expect_status 2; then
        if [[ -f "$fake_checkout/keep" && -f "$fake_checkout/Screenshots/Photos/keep.jpg" ]]; then pass
        else fail "unsafe output cleanup removed an input"; fi
    fi
done
run_script "refused output planning does not create a missing source directory" \
    bash -c 'source "$1"; repository_root="$2"; screenshot_output_directory "$2/OpenHikes/Shots/Nested" iPhone en_IE' _ \
    "$repository_root/Scripts/lib/screenshot-output.sh" "$fake_checkout"
if expect_status 2; then
    if [[ ! -e "$fake_checkout/OpenHikes" ]]; then pass
    else fail "refused planning created a source directory"; fi
fi
run_script "valid output planning also leaves missing parents untouched" \
    bash -c 'source "$1"; repository_root="$2"; screenshot_output_directory "$3/missing/nested" iPhone en_IE' _ \
    "$repository_root/Scripts/lib/screenshot-output.sh" "$fake_checkout" "$screens_output"
if expect_status 0; then
    if [[ ! -e "$screens_output/missing" ]]; then pass
    else fail "planning created the output root"; fi
fi
ln -s "$duo_set" "$work/capture-link"
run_script "screenshot output refuses a symbolic link before cleaning it" \
    bash -c 'source "$1"; repository_root="$2"; screenshot_output_directory "$3" iPhone en_IE' _ \
    "$repository_root/Scripts/lib/screenshot-output.sh" "$repository_root" "$work/capture-link"
if expect_status 2; then
    if [[ -f "$duo_set/01-current.png" ]]; then pass
    else fail "a linked capture was cleaned"; fi
fi

preserved_set="$work/screens-out/iphone_18_pro_max_en_ie_${screenshot_test_date}"
mkdir -p "$preserved_set"
touch "$preserved_set/03-prior.png"
preserved_library_set="$work/screens-out/iphone_18_pro_max_en_ie_2026_10_26"
mkdir -p "$preserved_library_set"
touch "$preserved_library_set/.openhikes-screenshot-set" "$preserved_library_set/01-prior.png"
STUB_DEVICES="$screens_prepared" \
STUB_SCREENSHOT_RESULTS="$work/screens-results.json" STUB_SCREENSHOT_ATTACHMENTS="$screens_attachments" \
    run_script "partial screenshot cleanup preserves earlier stamped-library captures" \
    "$screenshots" --frame 1 --frame 3 --clean --no-photos --no-retry --prepared-device "$pro_udid" \
    --pool-owner screenshot-tests --derived-data "$screens_dd" --output "$work/screens-out"
if expect_status 0 && expect_contains "$output" "Keeping earlier captures" "the cleanup decision"; then
    if [[ -f "$preserved_library_set/01-prior.png" ]]; then pass
    else fail "a partial clean run deleted a skipped library frame"; fi
fi
touch "$preserved_set/03-prior.png"
STUB_DEVICES="$screens_prepared" STUB_XCODEBUILD_STATUS=65 \
    run_script "a failed screenshot build preserves earlier captures even with --clean" \
    "$screenshots" --frame 3 --clean --no-photos --no-retry --prepared-device "$pro_udid" \
    --pool-owner screenshot-tests --derived-data "$screens_dd" --output "$work/screens-out"
if expect_status 1; then
    if [[ -f "$preserved_set/03-prior.png" ]]; then pass
    else fail "the failed build erased an earlier capture"; fi
fi
STUB_DEVICES="$screens_prepared" \
    run_script "a screenshot run with nothing to shoot preserves earlier output" \
    "$screenshots" --frame 1 --clean --no-photos --prepared-device "$pro_udid" \
    --pool-owner screenshot-tests --derived-data "$screens_dd" --output "$work/screens-out"
if expect_status 0 && expect_contains "$output" "nothing left to shoot" "the skip"; then
    if [[ -f "$preserved_set/03-prior.png" ]]; then pass
    else fail "the empty selection erased an earlier capture"; fi
fi

# A frame attached before a test fails or crashes is never an upload frame,
# even if xcodebuild's printed summary is green and its exit status is zero.
sed 's/"Passed"/"Failed"/g' "$work/screens-results.json" > "$work/screens-crashed.json"
STUB_DEVICES="$screens_prepared" STUB_SCREENSHOT_RESULTS="$work/screens-crashed.json" \
STUB_SCREENSHOT_ATTACHMENTS="$screens_attachments" \
    run_script "screenshots rejects attachments from tests that did not pass despite a green process" \
    "$screenshots" --frame 3 --no-photos --no-retry --prepared-device "$pro_udid" \
    --pool-owner screenshot-tests --derived-data "$screens_dd" --output "$work/screens-out"
if expect_status 1 \
    && expect_contains "$output" "FAILED — not shot: 03" "the output" \
    && expect_absent "$calls" "xcresulttool export attachments" "the recorded calls"; then pass; fi

for unreadable in "" 'not a test result' '{"testNodes": ' '{"devices": []}' \
    '{"testNodes":{"a":{"nodeType":"Test Case","nodeIdentifier":"ScreenshotUITests/testA()","result":"Passed"}}}'; do
    printf '%s' "$unreadable" > "$work/screens-invalid.json"
    STUB_SCREENSHOT_RESULTS="$work/screens-invalid.json" STUB_SCREENSHOT_ATTACHMENTS="$screens_attachments" \
        run_script "screenshots refuses unreadable structured test results ($unreadable)" \
        bash -c 'set -o pipefail; source "$1"; export_screenshot_frames "$2" "$2-staging"' _ \
        "$repository_root/Scripts/lib/screenshots.sh" "$work/screens-invalid"
    if expect_status 0 \
        && expect_contains "$output" "Could not read screenshot test results" "the error" \
        && expect_absent "$calls" "xcresulttool export attachments" "the recorded calls"; then pass; fi
done

# Every frame of every test that passed, past a test that shot nothing, an
# attachment that lacks a name, and a test that failed one of its two runs.
screens_walk="$work/screens-walk"
mkdir -p "$screens_walk" "$work/screens-walk-out"
for frame in first second twice last; do cp "$fit_work/inner-portrait.png" "$screens_walk/$frame.png"; done
cat > "$screens_walk/manifest.json" <<'EOF'
[
  7,
  {"testIdentifier":"ScreenshotUITests/testShootsNothing()"},
  {"attachments":[{"exportedFileName":"twice.png","suggestedHumanReadableName":"05-nameless_0_uuid.png"}]},
  {"testIdentifier":"ScreenshotUITests/testRunsTwice()","attachments":[
    {"exportedFileName":"twice.png","suggestedHumanReadableName":"04-twice_0_uuid.png"}]},
  {"testIdentifier":"ScreenshotUITests/testShootsTwo()","attachments":[
    {"exportedFileName":"first.png","suggestedHumanReadableName":"01-first_0_uuid.png"},
    7,
    {"suggestedHumanReadableName":"06-no-file_0_uuid.png"},
    {"exportedFileName":"twice.png"},
    {"exportedFileName":"twice.png","suggestedHumanReadableName":[]},
    {"exportedFileName":"second.png","suggestedHumanReadableName":"02-second_0_uuid.png"}]},
  {"testIdentifier":"ScreenshotUITests/testShootsLast()","attachments":[
    {"exportedFileName":"last.png","suggestedHumanReadableName":"03-last_0_uuid.png"}]}
]
EOF
cat > "$work/screens-walk.json" <<'EOF'
{"testNodes":[{"nodeType":"Test Plan","children":[{"nodeType":"Test Suite","children":[
  {"nodeType":"Test Case","nodeIdentifier":"ScreenshotUITests/testShootsNothing()","result":"Passed"},
  {"nodeType":"Test Case","nodeIdentifier":"ScreenshotUITests/testRunsTwice()","result":"Passed"},
  {"nodeType":"Test Case","nodeIdentifier":"ScreenshotUITests/testRunsTwice()","result":"Failed"},
  {"nodeType":"Test Case","nodeIdentifier":"ScreenshotUITests/testShootsTwo()","result":"Passed",
   "children":[{"nodeType":"Repetition","result":"Passed"}]},
  {"nodeType":"Test Case","nodeIdentifier":"ScreenshotUITests/testShootsLast()","result":"Passed"}
]}]}]}
EOF
STUB_SCREENSHOT_RESULTS="$work/screens-walk.json" STUB_SCREENSHOT_ATTACHMENTS="$screens_walk" \
    run_script "screenshots exports every frame of every test that passed, and of no other" \
    bash -c 'source "$1"; output_dir="$2"; export_screenshot_frames "$3" "$3-staging" 2> /dev/null' _ \
    "$repository_root/Scripts/lib/screenshots.sh" "$work/screens-walk-out" "$work/screens-walk-run"
if expect_status 0; then
    walked="$(tr '\n' ' ' <<< "$output")$(cd "$work/screens-walk-out" && printf '%s ' *)"
    if [[ "$walked" == "01 02 03 01-first.png 02-second.png 03-last.png " ]]; then
        pass
    else
        fail "expected the three passing frames and no other" "$walked"
    fi
fi

screens_runs="$work/screens-retention"
for run_number in 01 02 03 04 05 06 07; do
    mkdir -p "$screens_runs/$run_number"
    touch "$screens_runs/$run_number/.complete"
done
mkdir -p "$screens_runs/08" "$screens_runs/active"
run_script "screenshots retains five completed runs and leaves active evidence alone" \
    bash -c 'source "$1"; screenshot_runs_dir="$2"; screenshot_log_dir="$2/08"; finish_screenshot_run' _ \
    "$repository_root/Scripts/lib/screenshots.sh" "$screens_runs"
if expect_status 0; then
    retained="$(find "$screens_runs" -name .complete | wc -l | tr -d ' ')"
    if [[ "$retained" == 5 && ! -d "$screens_runs/03" && -d "$screens_runs/04" \
        && -d "$screens_runs/08" && -d "$screens_runs/active" ]]; then
        pass
    else
        fail "expected only the five newest completed runs and the active run"
    fi
fi

echo
echo "Simulator pool"

# Every case names its owner, so nothing here reads the Claude Code session this
# suite may be running in, and the claims go into the work directory.
#
# Starting clean is a clone of the pool's template, settled by the first case
# below, and an erase only when none can be settled. A clone has a new UDID, so
# a case that replaces Pool 1 moves `pool_one` on to the clone.
sim_pool="$repository_root/Scripts/sim-pool.sh"
export OPENHIKES_SIM_POOL_DIR="$work/sim-pool"
pool_fixture="$work/devices-pool.txt"
pool_one="A0000000-0000-4000-8000-000000000001"
pool_two="A0000000-0000-4000-8000-000000000002"
pool_template="A0000000-0000-4000-8000-0000000000f0"
pool_template_name="OpenHikes Template (iPhone 18 Pro, iOS 27.0)"
cat > "$pool_fixture" <<'EOF'
== Devices ==
-- watchOS 27.0 --
    Apple Watch SE 3 (40mm) (33333333-3333-3333-3333-333333333333) (Shutdown)
-- iOS 27.0 --
    iPhone 18 Pro (77777777-7777-7777-7777-777777777777) (Booted)
EOF
export STUB_DEVICES="$pool_fixture"
asset_jobs_table "$pool_template" 0

# The stubs on PATH, for a step between cases that is not itself a case.
pool_step() {
    PATH="$stub_bin:/usr/bin:/bin:/usr/sbin:/sbin" "$sim_pool" "$@" >/dev/null 2>&1
}

STUB_CREATED_UDID="$pool_template" STUB_CLONED_UDID="$pool_one" \
    run_script "sim-pool settles a template and clones the first device from it" \
    "$sim_pool" acquire --owner alpha
settled_at="$(call_line "simctl shutdown $pool_template")"
cloned_at="$(call_line "simctl clone $pool_template OpenHikes Pool 1")"
if expect_status 0 \
    && expect_contains "$calls" \
        "simctl create $pool_template_name iPhone 18 Pro com.apple.CoreSimulator.SimRuntime.iOS-27-0" \
        "the recorded calls" \
    && expect_contains "$calls" "simctl bootstatus $pool_template -b" "the recorded calls" \
    && expect_contains "$calls" "simctl bootstatus $pool_one -b" "the recorded calls" \
    && expect_contains "$calls" "simctl privacy $pool_one grant photos tappium.com.OpenHikes" "the recorded calls" \
    && expect_absent "$calls" "simctl create OpenHikes Pool" "the recorded calls" \
    && expect_absent "$calls" "simctl erase" "the recorded calls" \
    && expect_absent "$calls" "77777777" "the recorded calls"; then
    if [[ "$(printf '%s\n' "$output" | tail -n 1)" != "$pool_one" ]]; then
        fail "did not end its output with the device's UDID" "$output"
    elif (( settled_at == 0 || settled_at > cloned_at )); then
        fail "cloned the template before shutting it down — lines $settled_at, $cloned_at" "$calls"
    else
        pass
    fi
fi

run_script "sim-pool gives an owner back its own device, data and all" \
    "$sim_pool" acquire --owner alpha
if expect_status 0 \
    && expect_contains "$output" "$pool_one" "the output" \
    && expect_absent "$calls" "simctl create" "the recorded calls" \
    && expect_absent "$calls" "simctl clone" "the recorded calls" \
    && expect_absent "$calls" "simctl erase" "the recorded calls" \
    && expect_contains "$calls" "simctl privacy $pool_one grant photos tappium.com.OpenHikes" "the recorded calls"; then
    pass
fi

STUB_CLONED_UDID="$pool_two" \
    run_script "sim-pool clones the next number from the settled template" \
    "$sim_pool" acquire --owner beta
if expect_status 0 \
    && expect_contains "$calls" "simctl clone $pool_template OpenHikes Pool 2" "the recorded calls" \
    && expect_contains "$output" "$pool_two" "the output" \
    && expect_absent "$calls" "simctl create" "the recorded calls" \
    && expect_absent "$calls" "simctl bootstatus $pool_template" "the recorded calls"; then
    pass
fi

OPENHIKES_SIM_POOL_MAX=2 \
    run_script "sim-pool refuses to grow past its cap" \
    "$sim_pool" acquire --owner gamma
if expect_status 1 \
    && expect_contains "$output" "at its cap of 2" "the error" \
    && expect_contains "$output" "$pool_template_name  $pool_template  Shutdown settled 0d ago" \
        "the status it printed" \
    && expect_absent "$calls" "simctl create" "the recorded calls" \
    && expect_absent "$calls" "simctl clone" "the recorded calls"; then
    pass
fi

# The next option is not the owner's name.
run_script "sim-pool needs a value with --owner" \
    "$sim_pool" acquire --owner --keep-data
if expect_status 2 \
    && expect_contains "$output" "Missing value for --owner" "the error" \
    && expect_absent "$calls" "simctl" "the recorded calls"; then
    pass
fi

run_script "sim-pool release gives the device back" \
    "$sim_pool" release --owner alpha
if expect_status 0 \
    && expect_contains "$output" "Released OpenHikes Pool 1" "the output" \
    && expect_contains "$(cat "$OPENHIKES_SIM_POOL_DIR/$pool_one.claim")" "released=" "the claim"; then
    pass
fi

# Nobody has had it since, so there is nothing to clean: the same device, as
# its owner left it.
run_script "sim-pool gives a released device back to its last owner untouched" \
    "$sim_pool" acquire --owner alpha
if expect_status 0 \
    && expect_contains "$output" "$pool_one" "the output" \
    && expect_absent "$calls" "simctl clone" "the recorded calls" \
    && expect_absent "$calls" "simctl delete" "the recorded calls" \
    && expect_absent "$calls" "simctl erase" "the recorded calls"; then
    pass
fi
pool_step release --owner alpha || true

pool_one_clone="A0000000-0000-4000-8000-000000000003"
STUB_CLONED_UDID="$pool_one_clone" \
    run_script "sim-pool hands a released device to the next owner as a clean clone" \
    "$sim_pool" acquire --owner gamma
if expect_status 0 \
    && expect_contains "$output" "$pool_one_clone" "the output" \
    && expect_contains "$calls" "simctl clone $pool_template OpenHikes Pool 1 (replacing)" "the recorded calls" \
    && expect_contains "$calls" "simctl delete $pool_one" "the recorded calls" \
    && expect_contains "$calls" "simctl rename $pool_one_clone OpenHikes Pool 1" "the recorded calls" \
    && expect_absent "$calls" "simctl erase" "the recorded calls" \
    && expect_absent "$calls" "simctl create" "the recorded calls"; then
    # The grant on the clone, after it has taken Pool 1's name.
    renamed_at="$(call_line "simctl rename $pool_one_clone")"
    grant_at="$(call_line "simctl privacy $pool_one_clone grant photos")"
    if (( renamed_at > 0 && grant_at > renamed_at )); then
        pass
    else
        fail "granted the photo library before the clone took over, or not at all" "$calls"
    fi
fi
pool_one="$pool_one_clone"

# A claim whose process has exited is one nobody holds. The PID is a process
# this suite started and waited for, so it is certainly gone.
true & dead_pid=$!
wait "$dead_pid"
printf 'owner=gamma\npid=%s\nstarted=\nclaimed=0\n' "$dead_pid" > "$OPENHIKES_SIM_POOL_DIR/$pool_one.claim"
run_script "sim-pool takes over a claim whose process has exited" \
    "$sim_pool" acquire --owner delta --keep-data
if expect_status 0 \
    && expect_contains "$output" "$pool_one" "the output" \
    && expect_absent "$calls" "simctl clone" "the recorded calls" \
    && expect_absent "$calls" "simctl erase" "the recorded calls"; then
    pass
fi

pool_one_clone="A0000000-0000-4000-8000-000000000004"
OPENHIKES_SIM_POOL_TTL_MINUTES=0 STUB_CLONED_UDID="$pool_one_clone" \
    run_script "sim-pool takes over a claim left idle past its lease" \
    "$sim_pool" acquire --owner epsilon
if expect_status 0 \
    && expect_contains "$output" "$pool_one_clone" "the output" \
    && expect_contains "$calls" "simctl delete $pool_one" "the recorded calls"; then
    pass
fi
pool_one="$pool_one_clone"

# Neither device has a claim, but each has a run on it: a process naming Pool
# 1's UDID — `bash -c` puts it on its own command line as `$0`, and it waits on
# a pipe this suite closes rather than on a duration — and a live
# Scripts/run-ui-tests.sh lock on Pool 2.
holder_fifo="$work/holder.fifo"
mkfifo "$holder_fifo"
bash -c 'read -r _ < "$1"' "$pool_one" "$holder_fifo" & holder_pid=$!
rm -f "$OPENHIKES_SIM_POOL_DIR"/*.claim
mkdir -p "$OPENHIKES_UI_TEST_LOCK_DIR/$pool_two.lock"
printf '%s\n' "$$" > "$OPENHIKES_UI_TEST_LOCK_DIR/$pool_two.lock/pid"
OPENHIKES_SIM_POOL_MAX=2 \
    run_script "sim-pool never hands out a device a run is using" \
    "$sim_pool" acquire --owner zeta
echo > "$holder_fifo"
wait "$holder_pid" 2>/dev/null || true
rm -rf "$OPENHIKES_UI_TEST_LOCK_DIR/$pool_two.lock"
if expect_status 1 \
    && expect_contains "$output" "busy" "the status it printed" \
    && expect_absent "$calls" "simctl clone" "the recorded calls" \
    && expect_absent "$calls" "simctl delete" "the recorded calls" \
    && expect_absent "$calls" "simctl erase" "the recorded calls"; then
    pass
fi

mkdir "$OPENHIKES_UI_TEST_LOCK_DIR/$pool_two.lock"
run_script "sim-pool reads a UI test lock that names no process yet as held" \
    "$sim_pool" status
rmdir "${OPENHIKES_UI_TEST_LOCK_DIR:?}/${pool_two:?}.lock"
if expect_status 0 \
    && expect_contains "$output" "OpenHikes Pool 2  $pool_two  Shutdown busy" "the status"; then
    pass
fi

run_script "sim-pool prune keeps the lowest free devices and deletes the rest" \
    "$sim_pool" prune --keep 1
if expect_status 0 \
    && expect_contains "$calls" "simctl delete $pool_two" "the recorded calls" \
    && expect_absent "$calls" "simctl delete $pool_one" "the recorded calls" \
    && expect_absent "$calls" "simctl delete $pool_template" "the recorded calls"; then
    pass
fi

run_script "sim-pool refuses to adopt a booted simulator" \
    "$sim_pool" adopt "iPhone 18 Pro"
if expect_status 1 \
    && expect_contains "$output" "only an idle, shut-down simulator" "the error" \
    && expect_absent "$calls" "simctl rename" "the recorded calls"; then
    pass
fi

# Idle and shut down, which is everything adopt asks of a device — and the one
# simulator whose loss would cost the next hand-off its download again.
run_script "sim-pool refuses to adopt a template" \
    "$sim_pool" adopt "$pool_template_name"
if expect_status 1 \
    && expect_contains "$output" "is a template the pool clones from" "the error" \
    && expect_absent "$calls" "simctl rename" "the recorded calls"; then
    pass
fi

# A refresh age of no days makes the template due, which a week does for real.
pool_one_clone="A0000000-0000-4000-8000-000000000005"
OPENHIKES_SIM_TEMPLATE_REFRESH_DAYS=0 STUB_CLONED_UDID="$pool_one_clone" \
    run_script "sim-pool refreshes a template that is due before cloning it" \
    "$sim_pool" acquire --owner eta
refreshed_at="$(call_line "simctl bootstatus $pool_template -b")"
settled_at="$(call_line "simctl shutdown $pool_template")"
cloned_at="$(call_line "simctl clone $pool_template OpenHikes Pool 1 (replacing)")"
if expect_status 0 \
    && expect_contains "$output" "Refreshing $pool_template_name" "the output" \
    && expect_contains "$output" "$pool_one_clone" "the output" \
    && expect_absent "$calls" "simctl create" "the recorded calls"; then
    if (( refreshed_at > 0 && refreshed_at < settled_at && settled_at < cloned_at )); then
        pass
    else
        fail "expected boot, shutdown, then clone — got lines $refreshed_at, $settled_at, $cloned_at" "$calls"
    fi
fi
pool_one="$pool_one_clone"
pool_step release --owner eta || true

# A refresh still downloading at its deadline leaves the template it started
# from, which has settled before: the device is cloned from it as it is, not
# erased into the download the template exists to save.
asset_jobs_table "$pool_template" 2
pool_one_clone="A0000000-0000-4000-8000-000000000006"
OPENHIKES_SIM_TEMPLATE_REFRESH_DAYS=0 OPENHIKES_SIM_TEMPLATE_SETTLE_SECONDS=0 \
STUB_CLONED_UDID="$pool_one_clone" \
    run_script "sim-pool clones a template whose refresh runs out of time" \
    "$sim_pool" acquire --owner theta
if expect_status 0 \
    && expect_contains "$output" "still catching up" "the output" \
    && expect_contains "$output" "$pool_one_clone" "the output" \
    && expect_contains "$calls" "simctl shutdown $pool_template" "the recorded calls" \
    && expect_contains "$calls" "simctl clone $pool_template OpenHikes Pool 1 (replacing)" "the recorded calls" \
    && expect_absent "$calls" "simctl erase" "the recorded calls"; then
    pass
fi
pool_one="$pool_one_clone"
pool_step release --owner theta || true

# A template that has never settled and is still downloading at its deadline is
# no template: the device is erased rather than not handed out.
rm -f "$OPENHIKES_SIM_TEMPLATE_DIR/$pool_template.settled"
OPENHIKES_SIM_TEMPLATE_SETTLE_SECONDS=0 \
    run_script "sim-pool erases as before when no template settles" \
    "$sim_pool" acquire --owner iota
if expect_status 0 \
    && expect_contains "$output" "still downloading" "the output" \
    && expect_contains "$output" "Without a template" "the output" \
    && expect_contains "$calls" "simctl shutdown $pool_template" "the recorded calls" \
    && expect_contains "$calls" "simctl erase $pool_one" "the recorded calls" \
    && expect_absent "$calls" "simctl clone" "the recorded calls"; then
    pass
fi

# Both locks an acquire takes, the pool's and the templates', left by a run
# that was killed holding them.
true & dead_pid=$!
wait "$dead_pid"
for lock in "$OPENHIKES_SIM_POOL_DIR/.lock" "$OPENHIKES_SIM_TEMPLATE_DIR/.lock"; do
    mkdir "$lock"
    printf '%s\n' "$dead_pid" > "$lock/pid"
done
touch "$OPENHIKES_SIM_TEMPLATE_DIR/$pool_template.settled"
pool_step release --owner iota || true
pool_one_clone="A0000000-0000-4000-8000-000000000007"
STUB_CLONED_UDID="$pool_one_clone" \
    run_script "sim-pool takes over the locks of a run that was killed" \
    "$sim_pool" acquire --owner kappa
if expect_status 0 \
    && expect_contains "$output" "$pool_one_clone" "the output" \
    && expect_contains "$calls" "simctl clone $pool_template" "the recorded calls"; then
    if [[ -e "$OPENHIKES_SIM_POOL_DIR/.lock" || -e "$OPENHIKES_SIM_TEMPLATE_DIR/.lock" ]]; then
        fail "a lock outlived the acquire"
    else
        pass
    fi
fi

# What acquires stopped partway leave: two clones for Pool 1, which is still
# there, and two for Pool 2, which is not. One of them has a claim of the
# caller's own, whose process has exited. A clone somebody is using and the
# clones of other devices are none of the pool's to clear.
leftover() { printf 'A0000000-0000-4000-8000-00000000020%s' "$1"; }
printf 'owner=phi\npid=%s\nstarted=\nclaimed=0\n' "$dead_pid" > "$OPENHIKES_SIM_POOL_DIR/$(leftover 1).claim"
printf 'owner=upsilon\npid=%s\nstarted=\nclaimed=0\n' "$$" > "$OPENHIKES_SIM_POOL_DIR/$(leftover 5).claim"
for command in "prune --owner phi --keep 5" "acquire --owner phi --keep-data"; do
    cat > "$work/devices-leftovers.txt" <<EOF
== Devices ==
-- iOS 27.0 --
    OpenHikes Pool 1 ($(leftover 0)) (Shutdown)
    OpenHikes Pool 1 (replacing) ($(leftover 1)) (Shutdown)
    OpenHikes Pool 1 (replacing) ($(leftover 2)) (Booted)
    OpenHikes Pool 2 (replacing) ($(leftover 3)) (Shutdown)
    OpenHikes Pool 2 (replacing) ($(leftover 4)) (Shutdown)
    OpenHikes Pool 3 (replacing) ($(leftover 5)) (Booted)
    OpenHikes iPad 1 (replacing) ($(leftover 6)) (Shutdown)
    OpenHikes Pool iPad 1 (replacing) ($(leftover 7)) (Shutdown)
EOF
    # shellcheck disable=SC2086 # the command and its options
    STUB_DEVICES="$work/devices-leftovers.txt" \
        run_script "sim-pool ${command%% *} ends the replacements that stopped acquires left" \
        "$sim_pool" $command
    if expect_status 0; then
        left="$(sed 's/^ *//;s/ *$//' "$work/devices-leftovers.txt")"
        expected="== Devices ==
-- iOS 27.0 --
OpenHikes Pool 1 ($(leftover 0)) (Shutdown)
OpenHikes Pool 2 ($(leftover 3)) (Shutdown)
OpenHikes Pool 3 (replacing) ($(leftover 5)) (Booted)
OpenHikes iPad 1 (replacing) ($(leftover 6)) (Shutdown)
OpenHikes Pool iPad 1 (replacing) ($(leftover 7)) (Shutdown)"
        if [[ "$left" == "$expected" ]]; then
            pass
        else
            fail "left other devices than expected" "$left"
        fi
    fi
done

# A Pool 1 whose replacement prune cannot end, each in its own way: the clone
# cannot be renamed and is deleted instead, it cannot be deleted either, and the
# list that would say whether the old device is gone cannot be read.
leftovers="$work/devices-leftovers.txt"
leftover_fixture() {
    printf '== Devices ==\n-- iOS 27.0 --\n%s    OpenHikes Pool 1 (replacing) (%s) (Shutdown)\n' \
        "$1" "$(leftover 8)" > "$leftovers"
}
leftover_fixture ""
STUB_DEVICES="$leftovers" STUB_RENAME_FAILS=1 \
    run_script "sim-pool prune deletes a clone that cannot take the name of a device that is gone" \
    "$sim_pool" prune --owner phi --keep 5
if expect_status 0 && expect_absent "$(cat "$leftovers")" "$(leftover 8)" "the devices"; then
    pass
fi

leftover_fixture ""
STUB_DEVICES="$leftovers" STUB_RENAME_FAILS=1 STUB_DELETE_FAILS="$(leftover 8)" \
    run_script "sim-pool prune fails when it leaves a clone behind" \
    "$sim_pool" prune --owner phi --keep 5
if expect_status 1 \
    && expect_contains "$output" "could not clear $(leftover 8)" "the error"; then
    pass
fi

leftover_fixture "    OpenHikes Pool 1 ($(leftover 0)) (Shutdown)
"
STUB_DEVICES="$leftovers" STUB_LISTS_BEFORE_FAILING=1 \
    run_script "sim-pool prune does not take a list it cannot read for a device that is gone" \
    "$sim_pool" prune --owner phi --keep 5
if expect_status 1 \
    && expect_absent "$calls" "simctl rename" "the recorded calls" \
    && expect_absent "$calls" "simctl delete" "the recorded calls"; then
    pass
fi

# Two runs meet an acquire that has its clone and has not renamed it, which is
# when it lets go of the template lock: `rm` is a stub that then starts the
# script STUB_ONCE_CLONED names, once.
cat > "$stub_bin/rm" <<'STUB'
#!/usr/bin/env bash
/bin/rm "$@" || exit
if [[ -n "${STUB_ONCE_CLONED:-}" && "${!#}" == "$OPENHIKES_SIM_TEMPLATE_DIR/.lock" ]]; then
    once_cloned="$STUB_ONCE_CLONED"
    unset STUB_ONCE_CLONED
    "$once_cloned"
fi
exit 0
STUB

# The first kills it. What it leaves is then exactly what it had done, for a
# later run to end: nothing of the acquire goes on without its lock.
cat > "$work/kill-the-acquire" <<'STUB'
#!/usr/bin/env bash
kill -9 "$(cat "$OPENHIKES_SIM_POOL_DIR/.lock/pid")"
STUB
chmod +x "$stub_bin/rm" "$work/kill-the-acquire"
pool_step release --owner kappa || true
stopped_clone="A0000000-0000-4000-8000-00000000000b"
STUB_CLONED_UDID="$stopped_clone" STUB_ONCE_CLONED="$work/kill-the-acquire" \
    run_script "sim-pool replaces nothing once the acquire is killed" \
    "$sim_pool" acquire --owner sigma
if expect_status 137 \
    && expect_contains "$calls" "simctl clone $pool_template OpenHikes Pool 1 (replacing)" "the recorded calls" \
    && expect_absent "$calls" "simctl delete" "the recorded calls" \
    && expect_absent "$calls" "simctl rename" "the recorded calls"; then
    pass
fi
run_script "sim-pool prune clears the clone of an acquire that was killed" \
    "$sim_pool" prune --owner sigma --keep 5
if expect_status 0 \
    && expect_contains "$calls" "simctl delete $stopped_clone" "the recorded calls" \
    && expect_absent "$calls" "simctl delete $pool_one" "the recorded calls"; then
    pass
fi

# The second is a prune, to which that clone looks the same as one left behind:
# only the pool lock says that it is not. The acquire goes on once the prune
# waits for that lock, which a stub of `sleep` notes, or has ended.
cat > "$work/start-a-prune" <<'STUB'
#!/usr/bin/env bash
{
    STUB_CALL_LOG="$STUB_SECOND_RUN_LOG.calls" "$STUB_SECOND_RUN" prune --owner rho --keep 5 \
        > "$STUB_SECOND_RUN_LOG" 2>&1
    printf 'exited %s\n' "$?" >> "$STUB_SECOND_RUN_LOG"
} > /dev/null 2>&1 &
until [[ -e "$STUB_SECOND_RUN_LOG.waited" ]] || grep -q '^exited' "$STUB_SECOND_RUN_LOG" 2>/dev/null; do
    /bin/sleep 0.1
done
STUB
cat > "$stub_bin/sleep" <<'STUB'
#!/usr/bin/env bash
[[ -z "${STUB_SECOND_RUN_LOG:-}" ]] || : > "$STUB_SECOND_RUN_LOG.waited"
exec /bin/sleep "$@"
STUB
chmod +x "$work/start-a-prune" "$stub_bin/sleep"
second_run_log="$work/second-prune.log"
pool_one_clone="A0000000-0000-4000-8000-000000000008"
STUB_CLONED_UDID="$pool_one_clone" STUB_ONCE_CLONED="$work/start-a-prune" \
STUB_SECOND_RUN="$sim_pool" STUB_SECOND_RUN_LOG="$second_run_log" \
    run_script "sim-pool leaves alone the clone that a running acquire is about to rename" \
    "$sim_pool" acquire --owner sigma
while [[ -e "$second_run_log" ]] && ! grep -q '^exited' "$second_run_log"; do sleep 0.1; done
rm -f "${stub_bin:?}/rm" "${stub_bin:?}/sleep"
if expect_status 0 \
    && expect_contains "$calls" "simctl rename $pool_one_clone OpenHikes Pool 1" "the acquire's calls" \
    && expect_contains "$(cat "$second_run_log")" "exited 0" "the prune" \
    && expect_contains "$(cat "$second_run_log.calls")" "simctl list devices" "the prune's calls" \
    && expect_absent "$(cat "$second_run_log.calls")" "$pool_one_clone" "the prune's calls"; then
    pass
fi
pool_one="$pool_one_clone"
pool_step release --owner sigma || true

# The old device is deleted by the time the rename can fail, so the acquire has
# to choose again, and here finds nothing to choose.
pool_one_clone="A0000000-0000-4000-8000-000000000009"
pool_made="A0000000-0000-4000-8000-00000000000a"
STUB_RENAME_FAILS=1 STUB_CLONED_UDID="$pool_one_clone" STUB_CREATED_UDID="$pool_made" \
    run_script "sim-pool hands out no clone that could not take its name" \
    "$sim_pool" acquire --owner tau
if expect_status 0 \
    && expect_contains "$calls" "simctl delete $pool_one" "the recorded calls" \
    && expect_contains "$calls" "simctl delete $pool_one_clone" "the recorded calls" \
    && expect_contains "$calls" "simctl create OpenHikes Pool 1 iPhone 18 Pro" "the recorded calls" \
    && expect_absent "$calls" "simctl erase" "the recorded calls"; then
    if [[ "$(printf '%s\n' "$output" | tail -n 1)" == "$pool_made" ]]; then
        pass
    else
        fail "did not end its output with the device's UDID" "$output"
    fi
fi

# No lock is taken from a holder that is alive, or that has not written
# its PID yet. Asked of the function itself, since the pool waits two minutes.
for holder in "$$" ""; do
    held_lock="$work/held.lock"
    mkdir "$held_lock"
    [[ -z "$holder" ]] || printf '%s\n' "$holder" > "$held_lock/pid"
    run_script "take_lock leaves a lock held by $([[ -n "$holder" ]] && echo "a live process" || echo "a process it does not name yet")" \
        bash -c 'source "$1"; take_lock "$2" || { echo "held by [$lock_holder]"; exit 1; }' _ \
        "$repository_root/Scripts/lib/lock.sh" "$held_lock"
    if expect_status 1 && expect_contains "$output" "held by [$holder]" "the output"; then
        if [[ "$(cat "$held_lock/pid" 2>/dev/null || true)" == "$holder" && -d "$held_lock" ]]; then
            pass
        else
            fail "the holder's lock was changed"
        fi
    fi
    rm -rf "$held_lock"
done

# A pool on the deployment floor: an older runtime pinned, which the newest
# that runs the same device type must not displace, under a prefix of its own.
floor_template="A0000000-0000-4000-8000-0000000000f1"
floor_one="A0000000-0000-4000-8000-000000000101"
cat > "$work/runtimes-floor.json" <<'EOF'
{"runtimes":[{"identifier":"com.apple.CoreSimulator.SimRuntime.iOS-18-6","supportedDeviceTypes":[{"name":"iPhone 16 Pro"}]},{"identifier":"com.apple.CoreSimulator.SimRuntime.iOS-27-0","supportedDeviceTypes":[{"name":"iPhone 16 Pro"},{"name":"iPhone 18 Pro"}]}]}
EOF
cat > "$work/devices-floor.txt" <<'EOF'
== Devices ==
-- iOS 18.6 --
EOF
asset_jobs_table "$floor_template" 0
STUB_RUNTIMES="$work/runtimes-floor.json" STUB_DEVICES="$work/devices-floor.txt" \
OPENHIKES_SIM_POOL_PREFIX="OpenHikes Floor" OPENHIKES_SIM_POOL_DEVICE_TYPE="iPhone 16 Pro" \
OPENHIKES_SIM_POOL_RUNTIME="com.apple.CoreSimulator.SimRuntime.iOS-18-6" \
STUB_CREATED_UDID="$floor_template" STUB_CLONED_UDID="$floor_one" \
    run_script "sim-pool builds a pinned runtime's template rather than the newest one's" \
    "$sim_pool" acquire --owner floor
if expect_status 0 \
    && expect_contains "$calls" \
        "simctl create OpenHikes Template (iPhone 16 Pro, iOS 18.6) iPhone 16 Pro com.apple.CoreSimulator.SimRuntime.iOS-18-6" \
        "the recorded calls" \
    && expect_contains "$calls" "simctl clone $floor_template OpenHikes Floor 1" "the recorded calls" \
    && expect_absent "$calls" "iOS-27-0" "the recorded calls"; then
    if [[ "$(printf '%s\n' "$output" | tail -n 1)" != "$floor_one" ]]; then
        fail "did not end its output with the device's UDID" "$output"
    else
        pass
    fi
fi

# The newest runtime is one the listing says runs the device type, or one it
# names no device types for.
cat > "$work/runtimes-silent.json" <<'EOF'
{"runtimes":[{"identifier":"com.apple.CoreSimulator.SimRuntime.iOS-26-5","supportedDeviceTypes":[{"name":"iPhone 18 Pro"}]},{"identifier":"com.apple.CoreSimulator.SimRuntime.iOS-27-0"},{"identifier":"com.apple.CoreSimulator.SimRuntime.iOS-27-1","supportedDeviceTypes":[{"name":"iPhone 18 Pro Max"}]},{"identifier":"com.apple.CoreSimulator.SimRuntime.watchOS-27-2"}]}
EOF
STUB_RUNTIMES="$work/runtimes-silent.json" \
    run_script "a runtime listed with no device types is not ruled out" \
    bash -c 'source "$1"; newest_simulator_runtime iOS "iPhone 18 Pro"' _ \
    "$repository_root/Scripts/lib/simulator-templates.sh"
if expect_status 0; then
    if [[ "$output" == com.apple.CoreSimulator.SimRuntime.iOS-27-0 ]]; then pass
    else fail "expected the iOS 27.0 runtime" "$output"; fi
fi

# A listing that cannot be read, or that simctl failed after printing, is one
# with nothing in it, which the script that asked says. Failing instead would
# end that script without a word.
listed='{"runtimes":[{"identifier":"com.apple.CoreSimulator.SimRuntime.iOS-27-0"}],
    "devicetypes":[{"name":"iPhone 18 Pro","identifier":"phone"}]}'
for listing in "" "not a listing" '{"runtimes": [{"ident' "{}" "$listed"; do
    printf '%s' "$listing" > "$work/listing-unreadable.json"
    listing_fails=""
    [[ "$listing" != "$listed" ]] || listing_fails=1
    STUB_LISTING_FAILS="$listing_fails" STUB_RUNTIMES="$work/listing-unreadable.json" STUB_DEVICE_TYPES="$work/listing-unreadable.json" \
        run_script "the simulator listings find nothing in one they cannot read ($listing)" \
        bash -c 'set -euo pipefail; source "$1"
            runtime="$(newest_simulator_runtime iOS "iPhone 18 Pro")"
            identifier="$(simulator_device_type_identifier "iPhone 18 Pro")"
            echo "found [$runtime$identifier]"' _ \
        "$repository_root/Scripts/lib/simulator-templates.sh"
    if expect_status 0 && expect_contains "$output" "found []" "the output"; then pass; fi
done

echo "Render trace"

# Nothing can be recorded here, but a wrong conclusion would come from
# Scripts/lib/render-trace-report.swift: a body credited to the wrong view or
# step. So --report is run against tables in the shape `xctrace export` writes
# them: every value after its first a `ref`, each part of a message its own
# element, and one generic view name cut off mid-parameter the way a long one
# is.
render_trace="$repository_root/Scripts/render-trace.sh"
trace_fixture="$work/render-trace"
mkdir -p "$trace_fixture/run/render.trace" "$trace_fixture/run/run.xcresult"

# Recording began at 1791484382.817; the steps below begin at 383, 384 and
# 386, so a body at 1.5s is the launch's and one at 3.5s is the tap's.
cat > "$trace_fixture/toc.xml" <<'XML'
<?xml version="1.0"?>
<trace-toc><run number="1"><info><summary><start-date>2026-10-08T20:33:02.817+02:00</start-date></summary></info></run></trace-toc>
XML

# The bodies are pairs of tracepoints, so the fixture holds what could pair
# them wrongly: a body of SwiftUI's inside the launch's first and begun at
# the same instant, so that its time is a `ref`, an `END`'s second half,
# another process's body across one of the app's, a tracepoint of another
# code, and a body still open when the recording stopped. One names no
# module, which is SwiftUI's way with some views of its own, and one names a
# view the table of names lacks.
cat > "$trace_fixture/kdebug.xml" <<'XML'
<?xml version="1.0"?>
<trace-query-result>
<node xpath='//trace-toc[1]/run[1]/data[1]/table[5]'><schema name="kdebug"><col><mnemonic>time</mnemonic><name>Timestamp</name></col><col><mnemonic>thread</mnemonic><name>Thread</name></col><col><mnemonic>thread-state</mnemonic><name>Thread State</name></col><col><mnemonic>class</mnemonic><name>Class</name></col><col><mnemonic>subclass</mnemonic><name>Subclass</name></col><col><mnemonic>code</mnemonic><name>Code</name></col><col><mnemonic>function</mnemonic><name>Qualifier</name></col><col><mnemonic>arg1</mnemonic><name>Argument 1</name></col><col><mnemonic>arg2</mnemonic><name>Argument 2</name></col><col><mnemonic>arg3</mnemonic><name>Argument 3</name></col></schema><row><event-time id="1" fmt="00:01.500.000">1500000000</event-time><thread id="2" fmt="Main Thread (0x1) (OpenHikes, pid: 4242)"><tid id="3" fmt="0x1">1</tid><process id="4" fmt="OpenHikes (4242)"><pid id="5" fmt="4242">4242</pid></process></thread><sentinel/><kdebug-class id="6" fmt="MISC (0x14)">20</kdebug-class><kdebug-subclass id="7" fmt="0x11">17</kdebug-subclass><kdebug-code id="8" fmt="0x5">5</kdebug-code><kdebug-func id="9" fmt="START">1</kdebug-func><kdebug-arg id="10" fmt="0xeeeeb0b5b2b2eeee">17216892719917625070</kdebug-arg><kdebug-arg id="11" fmt="0x70ac000000000101">8118864228242161921</kdebug-arg><kdebug-arg id="12" fmt="0x70ac000000000100">8118864228242161920</kdebug-arg></row>
<row><event-time ref="1"/><thread ref="2"/><sentinel/><kdebug-class ref="6"/><kdebug-subclass ref="7"/><kdebug-code ref="8"/><kdebug-func ref="9"/><kdebug-arg ref="10"/><kdebug-arg id="13" fmt="0x70ac000000000104">8118864228242161924</kdebug-arg><kdebug-arg id="14" fmt="0x70ac000000000105">8118864228242161925</kdebug-arg></row>
<row><event-time id="15" fmt="00:01.500.500">1500500000</event-time><thread ref="2"/><sentinel/><kdebug-class ref="6"/><kdebug-subclass ref="7"/><kdebug-code ref="8"/><kdebug-func id="16" fmt="END">2</kdebug-func><kdebug-arg ref="10"/><kdebug-arg id="17" fmt="0x6a0">1696</kdebug-arg><kdebug-arg id="18" fmt="0x1">1</kdebug-arg></row>
<row><event-time ref="15"/><thread ref="2"/><sentinel/><kdebug-class ref="6"/><kdebug-subclass ref="7"/><kdebug-code ref="8"/><kdebug-func ref="16"/><kdebug-arg id="19" fmt="0xea89ce2">245931234</kdebug-arg><kdebug-arg id="20" fmt="0x0">0</kdebug-arg><kdebug-arg ref="20"/></row>
<row><event-time id="21" fmt="00:01.501.000">1501000000</event-time><thread ref="2"/><sentinel/><kdebug-class ref="6"/><kdebug-subclass ref="7"/><kdebug-code ref="8"/><kdebug-func ref="16"/><kdebug-arg ref="10"/><kdebug-arg ref="17"/><kdebug-arg ref="18"/></row>
<row><event-time ref="21"/><thread ref="2"/><sentinel/><kdebug-class ref="6"/><kdebug-subclass ref="7"/><kdebug-code ref="8"/><kdebug-func ref="16"/><kdebug-arg ref="19"/><kdebug-arg ref="20"/><kdebug-arg ref="20"/></row>
<row><event-time id="22" fmt="00:01.600.000">1600000000</event-time><thread ref="2"/><sentinel/><kdebug-class ref="6"/><kdebug-subclass ref="7"/><kdebug-code ref="8"/><kdebug-func ref="9"/><kdebug-arg ref="10"/><kdebug-arg id="23" fmt="0x70ac000000000102">8118864228242161922</kdebug-arg><kdebug-arg ref="12"/></row>
<row><event-time id="24" fmt="00:01.600.300">1600300000</event-time><thread ref="2"/><sentinel/><kdebug-class ref="6"/><kdebug-subclass ref="7"/><kdebug-code id="25" fmt="0x9">9</kdebug-code><kdebug-func ref="9"/><kdebug-arg ref="10"/><kdebug-arg ref="20"/><kdebug-arg ref="20"/></row>
<row><event-time id="26" fmt="00:01.600.400">1600400000</event-time><thread ref="2"/><sentinel/><kdebug-class ref="6"/><kdebug-subclass ref="7"/><kdebug-code ref="25"/><kdebug-func ref="16"/><kdebug-arg ref="10"/><kdebug-arg ref="20"/><kdebug-arg ref="20"/></row>
<row><event-time id="27" fmt="00:01.601.000">1601000000</event-time><thread ref="2"/><sentinel/><kdebug-class ref="6"/><kdebug-subclass ref="7"/><kdebug-code ref="8"/><kdebug-func ref="16"/><kdebug-arg ref="10"/><kdebug-arg ref="17"/><kdebug-arg ref="18"/></row>
<row><event-time ref="27"/><thread ref="2"/><sentinel/><kdebug-class ref="6"/><kdebug-subclass ref="7"/><kdebug-code ref="8"/><kdebug-func ref="16"/><kdebug-arg ref="19"/><kdebug-arg ref="20"/><kdebug-arg ref="20"/></row>
<row><event-time id="28" fmt="00:01.700.000">1700000000</event-time><thread id="48" fmt="Main Thread (0x7)"><tid id="49" fmt="0x7">7</tid></thread><sentinel/><kdebug-class ref="6"/><kdebug-subclass ref="7"/><kdebug-code ref="8"/><kdebug-func ref="9"/><kdebug-arg ref="10"/><kdebug-arg id="29" fmt="0x70ac000000000103">8118864228242161923</kdebug-arg><kdebug-arg ref="12"/></row>
<row><event-time id="30" fmt="00:01.701.000">1701000000</event-time><thread ref="48"/><sentinel/><kdebug-class ref="6"/><kdebug-subclass ref="7"/><kdebug-code ref="8"/><kdebug-func ref="16"/><kdebug-arg ref="10"/><kdebug-arg ref="17"/><kdebug-arg ref="18"/></row>
<row><event-time ref="30"/><thread ref="48"/><sentinel/><kdebug-class ref="6"/><kdebug-subclass ref="7"/><kdebug-code ref="8"/><kdebug-func ref="16"/><kdebug-arg ref="19"/><kdebug-arg ref="20"/><kdebug-arg ref="20"/></row>
<row><event-time id="31" fmt="00:01.750.000">1750000000</event-time><thread ref="2"/><sentinel/><kdebug-class ref="6"/><kdebug-subclass ref="7"/><kdebug-code ref="8"/><kdebug-func ref="9"/><kdebug-arg ref="10"/><kdebug-arg id="32" fmt="0x70ac000000000106">8118864228242161926</kdebug-arg><kdebug-arg ref="20"/></row>
<row><event-time id="33" fmt="00:01.751.000">1751000000</event-time><thread ref="2"/><sentinel/><kdebug-class ref="6"/><kdebug-subclass ref="7"/><kdebug-code ref="8"/><kdebug-func ref="16"/><kdebug-arg ref="10"/><kdebug-arg ref="17"/><kdebug-arg ref="18"/></row>
<row><event-time ref="33"/><thread ref="2"/><sentinel/><kdebug-class ref="6"/><kdebug-subclass ref="7"/><kdebug-code ref="8"/><kdebug-func ref="16"/><kdebug-arg ref="19"/><kdebug-arg ref="20"/><kdebug-arg ref="20"/></row>
<row><event-time id="34" fmt="00:01.800.000">1800000000</event-time><thread ref="2"/><sentinel/><kdebug-class ref="6"/><kdebug-subclass ref="7"/><kdebug-code ref="8"/><kdebug-func ref="9"/><kdebug-arg ref="10"/><kdebug-arg id="35" fmt="0x70ac000000000199">8118864228242162073</kdebug-arg><kdebug-arg ref="12"/></row>
<row><event-time id="36" fmt="00:01.801.000">1801000000</event-time><thread ref="2"/><sentinel/><kdebug-class ref="6"/><kdebug-subclass ref="7"/><kdebug-code ref="8"/><kdebug-func ref="16"/><kdebug-arg ref="10"/><kdebug-arg ref="17"/><kdebug-arg ref="18"/></row>
<row><event-time ref="36"/><thread ref="2"/><sentinel/><kdebug-class ref="6"/><kdebug-subclass ref="7"/><kdebug-code ref="8"/><kdebug-func ref="16"/><kdebug-arg ref="19"/><kdebug-arg ref="20"/><kdebug-arg ref="20"/></row>
<row><event-time id="37" fmt="00:03.500.000">3500000000</event-time><thread ref="2"/><sentinel/><kdebug-class ref="6"/><kdebug-subclass ref="7"/><kdebug-code ref="8"/><kdebug-func ref="9"/><kdebug-arg ref="10"/><kdebug-arg ref="23"/><kdebug-arg ref="12"/></row>
<row><event-time id="38" fmt="00:03.501.000">3501000000</event-time><thread ref="2"/><sentinel/><kdebug-class ref="6"/><kdebug-subclass ref="7"/><kdebug-code ref="8"/><kdebug-func ref="16"/><kdebug-arg ref="10"/><kdebug-arg ref="17"/><kdebug-arg ref="18"/></row>
<row><event-time ref="38"/><thread ref="2"/><sentinel/><kdebug-class ref="6"/><kdebug-subclass ref="7"/><kdebug-code ref="8"/><kdebug-func ref="16"/><kdebug-arg ref="19"/><kdebug-arg ref="20"/><kdebug-arg ref="20"/></row>
<row><event-time id="39" fmt="00:03.600.000">3600000000</event-time><thread ref="2"/><sentinel/><kdebug-class ref="6"/><kdebug-subclass ref="7"/><kdebug-code ref="8"/><kdebug-func ref="9"/><kdebug-arg ref="10"/><kdebug-arg ref="23"/><kdebug-arg ref="12"/></row>
<row><event-time id="40" fmt="00:03.600.500">3600500000</event-time><thread id="41" fmt="Main Thread (0x9) (OpenHikes, pid: 5151)"><tid id="42" fmt="0x9">9</tid><process id="43" fmt="OpenHikes (5151)"><pid id="44" fmt="5151">5151</pid></process></thread><sentinel/><kdebug-class ref="6"/><kdebug-subclass ref="7"/><kdebug-code ref="8"/><kdebug-func ref="9"/><kdebug-arg ref="10"/><kdebug-arg ref="23"/><kdebug-arg ref="12"/></row>
<row><event-time id="45" fmt="00:03.601.000">3601000000</event-time><thread ref="2"/><sentinel/><kdebug-class ref="6"/><kdebug-subclass ref="7"/><kdebug-code ref="8"/><kdebug-func ref="16"/><kdebug-arg ref="10"/><kdebug-arg ref="17"/><kdebug-arg ref="18"/></row>
<row><event-time ref="45"/><thread ref="2"/><sentinel/><kdebug-class ref="6"/><kdebug-subclass ref="7"/><kdebug-code ref="8"/><kdebug-func ref="16"/><kdebug-arg ref="19"/><kdebug-arg ref="20"/><kdebug-arg ref="20"/></row>
<row><event-time id="46" fmt="00:03.601.500">3601500000</event-time><thread ref="41"/><sentinel/><kdebug-class ref="6"/><kdebug-subclass ref="7"/><kdebug-code ref="8"/><kdebug-func ref="16"/><kdebug-arg ref="10"/><kdebug-arg ref="17"/><kdebug-arg ref="18"/></row>
<row><event-time ref="46"/><thread ref="41"/><sentinel/><kdebug-class ref="6"/><kdebug-subclass ref="7"/><kdebug-code ref="8"/><kdebug-func ref="16"/><kdebug-arg ref="19"/><kdebug-arg ref="20"/><kdebug-arg ref="20"/></row>
<row><event-time id="47" fmt="00:03.800.000">3800000000</event-time><thread ref="2"/><sentinel/><kdebug-class ref="6"/><kdebug-subclass ref="7"/><kdebug-code ref="8"/><kdebug-func ref="9"/><kdebug-arg ref="10"/><kdebug-arg ref="11"/><kdebug-arg ref="12"/></row>
<row><event-time id="50" fmt="00:03.801.000">3801000000</event-time><thread ref="2"/><sentinel/><kdebug-class ref="6"/><kdebug-subclass ref="7"/><kdebug-code ref="8"/><kdebug-func ref="16"/><kdebug-arg ref="10"/><kdebug-arg ref="17"/><kdebug-arg ref="18"/></row>
<row><event-time ref="50"/><thread ref="2"/><sentinel/><kdebug-class ref="6"/><kdebug-subclass ref="7"/><kdebug-code ref="8"/><kdebug-func ref="16"/><kdebug-arg ref="19"/><kdebug-arg ref="20"/><kdebug-arg ref="20"/></row>
<row><event-time id="51" fmt="00:03.900.000">3900000000</event-time><thread ref="2"/><sentinel/><kdebug-class ref="6"/><kdebug-subclass ref="7"/><kdebug-code ref="8"/><kdebug-func ref="9"/><kdebug-arg ref="10"/><kdebug-arg ref="23"/><kdebug-arg ref="12"/></row>
</node></trace-query-result>
XML

# Each name is given just before it is used and taken away just after.
cat > "$trace_fixture/kdebug-strings.xml" <<'XML'
<?xml version="1.0"?>
<trace-query-result>
<node xpath='//trace-toc[1]/run[1]/data[1]/table[2]'><schema name="kdebug-strings"><col><mnemonic>time</mnemonic><name>Timestamp</name></col><col><mnemonic>raw-string</mnemonic><name>Raw String</name></col><col><mnemonic>raw-string-id</mnemonic><name>Raw String ID</name></col></schema><row><event-time id="1" fmt="00:01.499.000">1499000000</event-time><raw-string id="2" fmt="OpenHikes.debug.dylib">OpenHikes.debug.dylib</raw-string><kdebug-string id="3" fmt="0x70ac000000000100">8118864228242161920</kdebug-string></row>
<row><event-time id="4" fmt="00:01.499.000">1499000500</event-time><raw-string id="5" fmt=""></raw-string><kdebug-string ref="3"/></row>
<row><event-time id="6" fmt="00:01.499.001">1499001000</event-time><raw-string id="7" fmt="OpenHikesView">OpenHikesView</raw-string><kdebug-string id="8" fmt="0x70ac000000000101">8118864228242161921</kdebug-string></row>
<row><event-time id="9" fmt="00:01.499.001">1499001500</event-time><raw-string ref="5"/><kdebug-string ref="8"/></row>
<row><event-time id="10" fmt="00:01.499.002">1499002000</event-time><raw-string id="11" fmt="MapScreenAlerts">MapScreenAlerts</raw-string><kdebug-string id="12" fmt="0x70ac000000000102">8118864228242161922</kdebug-string></row>
<row><event-time id="13" fmt="00:01.499.002">1499002500</event-time><raw-string ref="5"/><kdebug-string ref="12"/></row>
<row><event-time id="14" fmt="00:01.499.003">1499003000</event-time><raw-string id="15" fmt="GlassStack&lt;HStack&lt;TupleContent&lt;Pack{Image, Text">GlassStack&lt;HStack&lt;TupleContent&lt;Pack{Image, Text</raw-string><kdebug-string id="16" fmt="0x70ac000000000103">8118864228242161923</kdebug-string></row>
<row><event-time id="17" fmt="00:01.499.003">1499003500</event-time><raw-string ref="5"/><kdebug-string ref="16"/></row>
<row><event-time id="18" fmt="00:01.499.004">1499004000</event-time><raw-string id="19" fmt="MainMenuItemHost.RootView">MainMenuItemHost.RootView</raw-string><kdebug-string id="20" fmt="0x70ac000000000104">8118864228242161924</kdebug-string></row>
<row><event-time id="21" fmt="00:01.499.004">1499004500</event-time><raw-string ref="5"/><kdebug-string ref="20"/></row>
<row><event-time id="22" fmt="00:01.499.005">1499005000</event-time><raw-string id="23" fmt="SwiftUI">SwiftUI</raw-string><kdebug-string id="24" fmt="0x70ac000000000105">8118864228242161925</kdebug-string></row>
<row><event-time id="25" fmt="00:01.499.005">1499005500</event-time><raw-string ref="5"/><kdebug-string ref="24"/></row>
<row><event-time id="26" fmt="00:01.499.006">1499006000</event-time><raw-string id="27" fmt="Color">Color</raw-string><kdebug-string id="28" fmt="0x70ac000000000106">8118864228242161926</kdebug-string></row>
<row><event-time id="29" fmt="00:01.499.006">1499006500</event-time><raw-string ref="5"/><kdebug-string ref="28"/></row>
</node></trace-query-result>
XML

# An update names its property by address, so the fixture holds what could
# give one the wrong view or the wrong value before it: an address nothing was
# attached at, the same address in two processes, and one let go and attached
# again elsewhere, whose next value is a first one. The last message is in no
# form the report knows.
cat > "$trace_fixture/os-signpost.xml" <<'XML'
<?xml version="1.0"?>
<trace-query-result>
<node xpath='//trace-toc[1]/run[1]/data[1]/table[1]'><schema name="os-signpost"><col><mnemonic>time</mnemonic><name>Timestamp</name></col><col><mnemonic>thread</mnemonic><name>Thread</name></col><col><mnemonic>process</mnemonic><name>Process</name></col><col><mnemonic>event-type</mnemonic><name>Event Type</name></col><col><mnemonic>name</mnemonic><name>Name</name></col><col><mnemonic>message</mnemonic><name>Message</name></col></schema><row><event-time id="1" fmt="00:01.200.000">1200000000</event-time><thread id="2" fmt="Main Thread (0x1) (OpenHikes, pid: 4242)"><tid id="3" fmt="0x1">1</tid><process id="4" fmt="OpenHikes (4242)"><pid id="5" fmt="4242">4242</pid></process></thread><process ref="4"/><event-type id="6" fmt="Event">Event</event-type><signpost-name id="7" fmt="LinkUpdate">LinkUpdate</signpost-name><os-log-metadata id="8" fmt="Updated: Environment&lt;ScenePhase&gt; [ 0x50 ] - inactive"><narrative-text id="9" fmt="Updated: ">Updated: </narrative-text><string id="10" fmt="Environment&lt;ScenePhase&gt; [ 0x50 ] - inactive">Environment&lt;ScenePhase&gt; [ 0x50 ] - inactive</string></os-log-metadata></row>
<row><event-time id="11" fmt="00:01.300.000">1300000000</event-time><thread ref="2"/><process ref="4"/><event-type ref="6"/><signpost-name id="12" fmt="LinkCreate">LinkCreate</signpost-name><os-log-metadata id="13" fmt="Attached: State&lt;Bool&gt; [ 0x100 ] to OpenHikesView (in OpenHikes.debug.dylib) at offset +16 [10 513] (0x6)"><narrative-text id="14" fmt="Attached: ">Attached: </narrative-text><string id="15" fmt="State&lt;Bool&gt; [ 0x100 ] to OpenHikesView (in OpenHikes.debug.dylib) at offset +16 [10 513] (0x6)">State&lt;Bool&gt; [ 0x100 ] to OpenHikesView (in OpenHikes.debug.dylib) at offset +16 [10 513] (0x6)</string></os-log-metadata></row>
<row><event-time id="16" fmt="00:01.310.000">1310000000</event-time><thread ref="2"/><process ref="4"/><event-type ref="6"/><signpost-name ref="12"/><os-log-metadata id="17" fmt="Attached: Binding&lt;Bool&gt; [ 0x200 ] to MapScreenAlerts (in OpenHikes.debug.dylib) at offset +16 [10 513] (0x6)"><narrative-text ref="14"/><string id="18" fmt="Binding&lt;Bool&gt; [ 0x200 ] to MapScreenAlerts (in OpenHikes.debug.dylib) at offset +16 [10 513] (0x6)">Binding&lt;Bool&gt; [ 0x200 ] to MapScreenAlerts (in OpenHikes.debug.dylib) at offset +16 [10 513] (0x6)</string></os-log-metadata></row>
<row><event-time id="19" fmt="00:01.320.000">1320000000</event-time><thread ref="2"/><process ref="4"/><event-type ref="6"/><signpost-name ref="12"/><os-log-metadata id="20" fmt="Attached: State&lt;Optional&lt;Hike&gt;&gt; [ 0x300 ] to OpenHikesView (in OpenHikes.debug.dylib) at offset +16 [10 513] (0x6)"><narrative-text ref="14"/><string id="21" fmt="State&lt;Optional&lt;Hike&gt;&gt; [ 0x300 ] to OpenHikesView (in OpenHikes.debug.dylib) at offset +16 [10 513] (0x6)">State&lt;Optional&lt;Hike&gt;&gt; [ 0x300 ] to OpenHikesView (in OpenHikes.debug.dylib) at offset +16 [10 513] (0x6)</string></os-log-metadata></row>
<row><event-time id="22" fmt="00:01.330.000">1330000000</event-time><thread id="23" fmt="Main Thread (0x9) (OpenHikes, pid: 5151)"><tid id="24" fmt="0x9">9</tid><process id="25" fmt="OpenHikes (5151)"><pid id="26" fmt="5151">5151</pid></process></thread><process ref="25"/><event-type ref="6"/><signpost-name ref="12"/><os-log-metadata ref="17"/></row>
<row><event-time id="27" fmt="00:01.400.000">1400000000</event-time><thread ref="2"/><process ref="4"/><event-type ref="6"/><signpost-name ref="7"/><os-log-metadata id="28" fmt="Updated: State&lt;Bool&gt; [ 0x100 ] - false"><narrative-text ref="9"/><string id="29" fmt="State&lt;Bool&gt; [ 0x100 ] - false">State&lt;Bool&gt; [ 0x100 ] - false</string></os-log-metadata></row>
<row><event-time id="30" fmt="00:01.410.000">1410000000</event-time><thread ref="2"/><process ref="4"/><event-type ref="6"/><signpost-name ref="7"/><os-log-metadata id="31" fmt="Updated: Binding&lt;Bool&gt; [ 0x200 ] - false"><narrative-text ref="9"/><string id="32" fmt="Binding&lt;Bool&gt; [ 0x200 ] - false">Binding&lt;Bool&gt; [ 0x200 ] - false</string></os-log-metadata></row>
<row><event-time id="33" fmt="00:01.420.000">1420000000</event-time><thread ref="2"/><process ref="4"/><event-type ref="6"/><signpost-name ref="7"/><os-log-metadata id="34" fmt="Updated: State&lt;Optional&lt;Hike&gt;&gt; [ 0x300 ] - nil"><narrative-text ref="9"/><string id="35" fmt="State&lt;Optional&lt;Hike&gt;&gt; [ 0x300 ] - nil">State&lt;Optional&lt;Hike&gt;&gt; [ 0x300 ] - nil</string></os-log-metadata></row>
<row><event-time id="36" fmt="00:01.430.000">1430000000</event-time><thread ref="23"/><process ref="25"/><event-type ref="6"/><signpost-name ref="7"/><os-log-metadata ref="31"/></row>
<row><event-time id="37" fmt="00:01.440.000">1440000000</event-time><thread ref="2"/><process ref="4"/><event-type id="38" fmt="Begin">Begin</event-type><signpost-name id="39" fmt="PlatformViewUpdate">PlatformViewUpdate</signpost-name><os-log-metadata id="40" fmt="PlatformUpdate: (0x6) PlatformViewRepresentableAdaptor&lt;MapView&gt; [ 0x100 ]"><narrative-text id="41" fmt="PlatformUpdate: ">PlatformUpdate: </narrative-text><string id="42" fmt="(0x6) PlatformViewRepresentableAdaptor&lt;MapView&gt; [ 0x100 ]">(0x6) PlatformViewRepresentableAdaptor&lt;MapView&gt; [ 0x100 ]</string></os-log-metadata></row>
<row><event-time id="43" fmt="00:03.450.000">3450000000</event-time><thread ref="2"/><process ref="4"/><event-type ref="6"/><signpost-name ref="7"/><os-log-metadata ref="31"/></row>
<row><event-time id="44" fmt="00:03.550.000">3550000000</event-time><thread ref="23"/><process ref="25"/><event-type ref="6"/><signpost-name ref="7"/><os-log-metadata ref="31"/></row>
<row><event-time id="45" fmt="00:03.560.000">3560000000</event-time><thread ref="2"/><process ref="4"/><event-type ref="6"/><signpost-name id="46" fmt="LinkDestroy">LinkDestroy</signpost-name><os-log-metadata id="47" fmt="Detached: [ 0x100 ]"><narrative-text id="48" fmt="Detached: ">Detached: </narrative-text><string id="49" fmt="[ 0x100 ]">[ 0x100 ]</string></os-log-metadata></row>
<row><event-time id="50" fmt="00:03.570.000">3570000000</event-time><thread ref="2"/><process ref="4"/><event-type ref="6"/><signpost-name ref="12"/><os-log-metadata id="51" fmt="Attached: State&lt;Bool&gt; [ 0x100 ] to MapScreenAlerts (in OpenHikes.debug.dylib) at offset +16 [10 513] (0x6)"><narrative-text ref="14"/><string id="52" fmt="State&lt;Bool&gt; [ 0x100 ] to MapScreenAlerts (in OpenHikes.debug.dylib) at offset +16 [10 513] (0x6)">State&lt;Bool&gt; [ 0x100 ] to MapScreenAlerts (in OpenHikes.debug.dylib) at offset +16 [10 513] (0x6)</string></os-log-metadata></row>
<row><event-time id="53" fmt="00:03.580.000">3580000000</event-time><thread ref="2"/><process ref="4"/><event-type ref="6"/><signpost-name ref="7"/><os-log-metadata id="54" fmt="Updated: State&lt;Bool&gt; [ 0x100 ] - true"><narrative-text ref="9"/><string id="55" fmt="State&lt;Bool&gt; [ 0x100 ] - true">State&lt;Bool&gt; [ 0x100 ] - true</string></os-log-metadata></row>
<row><event-time id="56" fmt="00:03.750.000">3750000000</event-time><thread ref="2"/><process ref="4"/><event-type ref="6"/><signpost-name ref="7"/><os-log-metadata id="57" fmt="Updated: State&lt;Optional&lt;Hike&gt;&gt; [ 0x300 ] - Optional(OpenHikesData.Hike)"><narrative-text ref="9"/><string id="58" fmt="State&lt;Optional&lt;Hike&gt;&gt; [ 0x300 ] - Optional(OpenHikesData.Hike)">State&lt;Optional&lt;Hike&gt;&gt; [ 0x300 ] - Optional(OpenHikesData.Hike)</string></os-log-metadata></row>
<row><event-time id="59" fmt="00:03.850.000">3850000000</event-time><thread ref="2"/><process ref="4"/><event-type ref="6"/><signpost-name ref="7"/><os-log-metadata id="60" fmt="Changed: State&lt;Bool&gt; at 0x100"><narrative-text id="61" fmt="Changed: ">Changed: </narrative-text><string id="62" fmt="State&lt;Bool&gt; at 0x100">State&lt;Bool&gt; at 0x100</string></os-log-metadata></row>
</node></trace-query-result>
XML

cat > "$trace_fixture/tests.json" <<'JSON'
{"testNodes":[{"children":[{"children":[{"children":[{"name":"testOne()","nodeIdentifier":"OpenHikesUITests/testOne()","nodeType":"Test Case","result":"Passed","durationInSeconds":4.5}],"name":"OpenHikesUITests","nodeType":"Test Suite","result":"Passed"}],"name":"OpenHikesUITests","nodeType":"UI test bundle","result":"Passed"}],"name":"OpenHikes","nodeType":"Test Plan","result":"Passed"}]}
JSON

cat > "$trace_fixture/activities.json" <<'JSON'
{"testIdentifier":"OpenHikesUITests/testOne()","testRuns":[{"activities":[{"title":"Start Test at 2026-10-08 20:33:03.000","startTime":1791484383.0},{"title":"Open tappium.com.OpenHikes","startTime":1791484384.0,"childActivities":[{"title":"Wait for tappium.com.OpenHikes to idle","startTime":1791484384.5}]},{"title":"Tap \"Done\" Button","startTime":1791484386.0}]}]}
JSON

trace_run="$trace_fixture/run"
STUB_TRACE_DIR="$trace_fixture" \
    run_script "render-trace --report credits each body to its step and its cause" \
        "$render_trace" --report "$trace_run"
report="$(cat "$trace_run/report.md" 2>/dev/null || true)"
# The tap re-evaluated the alerts three times: twice after a binding that
# printed the same before and after, once with nothing named at all.
if expect_status 0 \
    && expect_contains "$output" "Report: $trace_run/report.md" "the output" \
    && expect_contains "$output" "| MapScreenAlerts | 4 | 4.0 |" "the summary printed" \
    && expect_contains "$report" '| 3 | MapScreenAlerts | OpenHikesUITests/testOne() | 2. Tap "Done" Button | Binding<Bool> (prints unchanged) ×2, unexplained ×1 |' "the hot spots" \
    && expect_contains "$report" "| OpenHikesView | 2 | 2.0 | State<Optional<Hike>> ×1, unexplained ×1 |" "the per-view table" \
    && expect_contains "$report" "| GlassStack<…> | 1 |" "the per-view table" \
    && expect_contains "$report" "1 body evaluation(s) named a view or a module the recording does not know and were left out." "the report" \
    && expect_contains "$report" "1 of SwiftUI's property signposts could not be read and were left out." "the report" \
    && expect_absent "$report" "could not be placed" "the report" \
    && expect_absent "$report" "left no property signposts" "the report" \
    && expect_absent "$report" "MainMenuItemHost" "the report" \
    && expect_absent "$report" "State<Bool>" "the report" \
    && expect_absent "$report" "busy on average" "the report" \
    && expect_absent "$report" "| CPU |" "the report"; then
    pass
fi

expected_tsv="test	step	view	bodies	nanoseconds	unexplained
OpenHikesUITests/testOne()	1. Open tappium.com.OpenHikes	GlassStack<…>	1	1000000	1
OpenHikesUITests/testOne()	1. Open tappium.com.OpenHikes	MapScreenAlerts	1	1000000	1
OpenHikesUITests/testOne()	1. Open tappium.com.OpenHikes	OpenHikesView	1	1000000	1
OpenHikesUITests/testOne()	2. Tap \"Done\" Button	MapScreenAlerts	3	3000000	1
OpenHikesUITests/testOne()	2. Tap \"Done\" Button	OpenHikesView	1	1000000	0"
current="render-trace --report writes one bodies.tsv row per test, step and view"
actual_tsv="$(cat "$trace_run/bodies.tsv" 2>/dev/null || true)"
if [[ "$actual_tsv" == "$expected_tsv" ]]; then
    pass
else
    fail "bodies.tsv is not what the fixture holds" "$(diff <(printf '%s\n' "$expected_tsv") <(printf '%s\n' "$actual_tsv") || true)"
fi

# The baseline is summed per test and view, so a body that moved from one
# step to another is not a change and a view that appeared is.
cat > "$trace_fixture/baseline.tsv" <<'TSV'
test	step	view	bodies	nanoseconds	unexplained
OpenHikesUITests/testOne()	1. Open tappium.com.OpenHikes	MapScreenAlerts	1	1000000	1
OpenHikesUITests/testOne()	2. Tap "Done" Button	MapScreenAlerts	1	1000000	1
OpenHikesUITests/testOne()	2. Tap "Done" Button	OpenHikesView	2	2000000	0
OpenHikesUITests/testGone()	2. Tap "Done" Button	OpenHikesView	9	9000000	0
TSV
STUB_TRACE_DIR="$trace_fixture" \
    run_script "render-trace --baseline reports each view whose count moved, and only those" \
        "$render_trace" --report "$trace_run" --baseline "$trace_fixture/baseline.tsv"
report="$(cat "$trace_run/report.md" 2>/dev/null || true)"
if expect_status 0 \
    && expect_contains "$report" "1 test(s) compared. Across the views that changed: 2 → 5 bodies." "the comparison" \
    && expect_contains "$report" "| OpenHikesUITests/testOne() | MapScreenAlerts | 2 | 4 | +2 |" "the comparison" \
    && expect_contains "$report" "| OpenHikesUITests/testOne() | GlassStack<…> | 0 | 1 | +1 |" "the comparison" \
    && expect_absent "$report" "| OpenHikesUITests/testOne() | OpenHikesView |" "the comparison" \
    && expect_absent "$report" "testGone" "the comparison"; then
    pass
fi

# SwiftUI's events are collected from every simulator on the machine, so the
# third alert body in the tap — process 5151's, which is not one of the app's
# on the recorded simulator — is another session's and must not be counted,
# and neither is the second binding update before it, which the same process
# sent. The launch's generic view is on a thread that names no process, and is
# kept and counted rather than guessed at.
filtered_run="$trace_fixture/filtered"
mkdir -p "$filtered_run/render.trace" "$filtered_run/run.xcresult"
printf '4242\n' > "$filtered_run/processes.txt"
STUB_TRACE_DIR="$trace_fixture" \
    run_script "render-trace leaves out another simulator's bodies" \
        "$render_trace" --report "$filtered_run"
report="$(cat "$filtered_run/report.md" 2>/dev/null || true)"
if expect_status 0 \
    && expect_contains "$report" "**1 bodies and 1 property updates from 1 other process(es) were left out**" "the report" \
    && expect_contains "$report" "1 event(s) could not be placed in a process and were kept." "the report" \
    && expect_contains "$report" "| MapScreenAlerts | 3 | 3.0 | Binding<Bool> (prints unchanged) ×1, unexplained ×2 |" "the per-view table" \
    && expect_contains "$report" "| OpenHikesView | 2 | 2.0 | State<Optional<Hike>> ×1, unexplained ×1 |" "the per-view table" \
    && expect_absent "$report" "| 3 | MapScreenAlerts |" "the hot spots"; then
    pass
fi

# Signposts are lost sooner than tracepoints are, and a launch without them
# reads as one whose every body ran for no reason, so the report says so.
silent_fixture="$work/render-trace-silent"
mkdir -p "$silent_fixture/run/render.trace" "$silent_fixture/run/run.xcresult"
cp "$trace_fixture"/*.xml "$trace_fixture"/*.json "$silent_fixture/"
sed -e '/^<row>/d' -e 's:</schema>.*:</schema>:' "$trace_fixture/os-signpost.xml" > "$silent_fixture/os-signpost.xml"
STUB_TRACE_DIR="$silent_fixture" \
    run_script "render-trace says which launches lost their property signposts" \
        "$render_trace" --report "$silent_fixture/run"
if expect_status 0 \
    && expect_contains "$(cat "$silent_fixture/run/report.md" 2>/dev/null || true)" \
        "**2 of the app's 2 launches left no property signposts**" "the report"; then
    pass
fi

# Two launches, and a test each: 4242 updated the alerts' binding after its last
# alert body, and 5151 drew the same view next without a signpost to its name.
# The update is 4242's alone, so 5151's body is unexplained, and the report says
# which test's causes are missing. The widget's process is one of the
# simulator's too and draws nothing of the app's, so it is no launch of the app
# even when every module is shown.
launches_fixture="$work/render-trace-launches"
launches_run="$launches_fixture/run"
mkdir -p "$launches_run/render.trace" "$launches_run/run.xcresult"
cp "$trace_fixture"/*.xml "$trace_fixture"/*.json "$launches_fixture/"
printf '4242\n5151\n6161\n' > "$launches_run/processes.txt"
sed -e '/<thread id="23"/d' -e '/<thread ref="23"/d' \
    -e 's:fmt="00\:03.450.000">3450000000<:fmt="00\:03.600.200">3600200000<:' \
    "$trace_fixture/os-signpost.xml" > "$launches_fixture/os-signpost.xml"
{
    sed '/^<\/node>/,$d' "$trace_fixture/kdebug.xml"
    widget_row='<sentinel/><kdebug-class ref="6"/><kdebug-subclass ref="7"/><kdebug-code ref="8"/>'
    printf '%s%s%s\n' \
        '<row><event-time id="900" fmt="00:03.950.000">3950000000</event-time><thread id="901" fmt="Main Thread (0xa) (OpenWidgetExtension, pid: 6161)"/>' \
        "$widget_row" \
        '<kdebug-func ref="9"/><kdebug-arg ref="10"/><kdebug-arg id="902" fmt="0x70ac000000000106">8118864228242161926</kdebug-arg><kdebug-arg id="903" fmt="0x0">0</kdebug-arg></row>'
    printf '%s%s%s\n' \
        '<row><event-time id="904" fmt="00:03.951.000">3951000000</event-time><thread ref="901"/>' \
        "$widget_row" \
        '<kdebug-func ref="16"/><kdebug-arg ref="10"/><kdebug-arg ref="903"/><kdebug-arg ref="903"/></row>'
    echo '</node></trace-query-result>'
} > "$launches_fixture/kdebug.xml"
cat > "$launches_fixture/activities.json" <<'JSON'
{"testIdentifier":"OpenHikesUITests/testOne()","testRuns":[{"activities":[{"title":"Start Test at 2026-10-08 20:33:03.000","startTime":1791484383.0}]},{"activities":[{"title":"Start Test at 2026-10-08 20:33:06.417","startTime":1791484386.4174}]}]}
JSON
STUB_TRACE_DIR="$launches_fixture" \
    run_script "render-trace gives a body no other launch's property updates" \
        "$render_trace" --report "$launches_run"
report="$(cat "$launches_run/report.md" 2>/dev/null || true)"
if expect_status 0 \
    && expect_contains "$(cat "$launches_run/bodies.tsv" 2>/dev/null || true)" \
        "OpenHikesUITests/testOne()	0. Start Test at 2026-10-08 20:33:06.417	MapScreenAlerts	1	1000000	1" "bodies.tsv"; then
    pass
fi
current="render-trace names the test whose launch lost its property signposts"
lost_launch="**1 of the app's 2 launches left no property signposts**"
if expect_contains "$report" "$lost_launch" "the report" \
    && expect_contains "$report" ": OpenHikesUITests/testOne() (pid 5151)." "the report" \
    && expect_absent "$report" "(pid 4242)" "the report"; then
    pass
fi
STUB_TRACE_DIR="$launches_fixture" \
    run_script "render-trace --all-modules counts the app's launches and not the widget's" \
        "$render_trace" --report "$launches_run" --all-modules
report="$(cat "$launches_run/report.md" 2>/dev/null || true)"
if expect_status 0 \
    && expect_contains "$report" "$lost_launch" "the report" \
    && expect_absent "$report" "(pid 6161)" "the report"; then
    pass
fi

# A report of no bodies would read as an app that never redraws, so a
# recording with none of the app's is an error instead.
none_run="$trace_fixture/none"
mkdir -p "$none_run/render.trace" "$none_run/run.xcresult"
printf '9999\n' > "$none_run/processes.txt"
sed 's/Main Thread (0x7)/Main Thread (0x7) (OpenHikes, pid: 5151)/' "$trace_fixture/kdebug.xml" > "$work/kdebug-placed.xml"
none_fixture="$work/render-trace-none"
mkdir -p "$none_fixture"
cp "$trace_fixture"/*.xml "$trace_fixture"/*.json "$none_fixture/"
mv "$work/kdebug-placed.xml" "$none_fixture/kdebug.xml"
STUB_TRACE_DIR="$none_fixture" \
    run_script "render-trace fails on a recording with none of the app's bodies" \
        "$render_trace" --report "$none_run"
if expect_status 1 \
    && expect_contains "$output" "the recording holds 9 SwiftUI bodies and none of them is the app's" "the error" \
    && expect_absent "$output" "Report:" "the output"; then
    pass
fi

# The script writes down how busy the CPU was while it records, and the report
# averages the readings in each test's window: here 20 and 90, from the launch
# until the 4.5 seconds the test took are up. The 40 after the test is not its.
# A window that holds no reading takes the last one before it.
loaded_run="$trace_fixture/loaded"
mkdir -p "$loaded_run/render.trace" "$loaded_run/run.xcresult"
cat > "$loaded_run/cpu.txt" <<'CPU'
cores 16
1791484380 10
1791484384 20
1791484386 90
1791484390 40
CPU
STUB_TRACE_DIR="$trace_fixture" \
    run_script "render-trace says how busy the machine was during each test" \
        "$render_trace" --report "$loaded_run" --baseline "$trace_fixture/baseline.tsv"
report="$(cat "$loaded_run/report.md" 2>/dev/null || true)"
if expect_status 0 \
    && expect_contains "$report" "The machine's CPU, 16 cores, was 55% busy on average in the quietest test run and 55% in the busiest." "the report" \
    && expect_contains "$report" "### OpenHikesUITests/testOne() — Passed, 7 bodies, 7.0 ms, CPU 55% busy" "the test's heading" \
    && expect_contains "$report" '| 3 | MapScreenAlerts | OpenHikesUITests/testOne() | 2. Tap "Done" Button | Binding<Bool> (prints unchanged) ×2, unexplained ×1 | 55% |' "the hot spots" \
    && expect_contains "$report" "| OpenHikesUITests/testOne() | MapScreenAlerts | 2 | 4 | +2 | 55% |" "the comparison"; then
    pass
fi
printf 'cores 16\n1791484380 31\n' > "$loaded_run/cpu.txt"
STUB_TRACE_DIR="$trace_fixture" \
    run_script "render-trace takes the last CPU reading before a test that holds none" \
        "$render_trace" --report "$loaded_run"
report="$(cat "$loaded_run/report.md" 2>/dev/null || true)"
if expect_status 0 \
    && expect_contains "$report" "### OpenHikesUITests/testOne() — Passed, 7 bodies, 7.0 ms, CPU 31% busy" "the test's heading"; then
    pass
fi

# A retried test gives each attempt's duration on a repetition of its own. The
# first is read from 383 for 4.5 seconds and the retry from 389 for 2, so the
# 90s between them and after the last are neither's.
retried_fixture="$work/render-trace-retried"
retried_run="$retried_fixture/run"
mkdir -p "$retried_run/render.trace" "$retried_run/run.xcresult"
cp "$trace_fixture"/*.xml "$retried_fixture/"
cat > "$retried_fixture/tests.json" <<'JSON'
{"testNodes":[{"children":[{"children":[{"children":[{"name":"testOne()","nodeIdentifier":"OpenHikesUITests/testOne()","nodeType":"Test Case","result":"Passed","durationInSeconds":3.25,"children":[{"name":"First Run","nodeIdentifier":"1","nodeType":"Repetition","result":"Failed","durationInSeconds":4.5},{"name":"Retry 1","nodeIdentifier":"2","nodeType":"Repetition","result":"Passed","durationInSeconds":2.0}]}],"name":"OpenHikesUITests","nodeType":"Test Suite","result":"Passed"}],"name":"OpenHikesUITests","nodeType":"UI test bundle","result":"Passed"}],"name":"OpenHikes","nodeType":"Test Plan","result":"Passed"}]}
JSON
cat > "$retried_fixture/activities.json" <<'JSON'
{"testIdentifier":"OpenHikesUITests/testOne()","testRuns":[{"activities":[{"title":"Start Test at 2026-10-08 20:33:03.000","startTime":1791484383.0},{"title":"Open tappium.com.OpenHikes","startTime":1791484384.0},{"title":"Tap \"Done\" Button","startTime":1791484386.0}]},{"activities":[{"title":"Start Test at 2026-10-08 20:33:09.000","startTime":1791484389.0},{"title":"Open tappium.com.OpenHikes","startTime":1791484389.5}]}]}
JSON
cat > "$retried_run/cpu.txt" <<'CPU'
cores 16
1791484384 10
1791484386 10
1791484388 90
1791484390 10
1791484392 90
1791484394 90
CPU
STUB_TRACE_DIR="$retried_fixture" \
    run_script "render-trace reads each attempt's CPU over its own seconds, not those between or after" \
        "$render_trace" --report "$retried_run"
report="$(cat "$retried_run/report.md" 2>/dev/null || true)"
if expect_status 0 \
    && expect_contains "$report" "was 10% busy on average in the quietest test run and 10% in the busiest." "the report" \
    && expect_contains "$report" "### OpenHikesUITests/testOne() (attempt 1) — Passed, 7 bodies, 7.0 ms, CPU 10% busy" "the first attempt's heading" \
    && expect_contains "$report" "### OpenHikesUITests/testOne() — Passed, 0 bodies, 0.0 ms, CPU 10% busy" "the retry's heading"; then
    pass
fi

# That retry holds no body, which is a recording lost and not a view that drew
# nothing, so the report names it and leaves it out of the comparison.
STUB_TRACE_DIR="$retried_fixture" \
    run_script "render-trace compares no attempt the recording holds no body of" \
        "$render_trace" --report "$retried_run" --baseline "$trace_fixture/baseline.tsv"
report="$(cat "$retried_run/report.md" 2>/dev/null || true)"
if expect_status 0 \
    && expect_contains "$report" "**The recording holds none of the app's bodies during 1 of 2 test run(s)**" "the report" \
    && expect_contains "$report" "1 test(s) not compared, because this recording holds none of the app's bodies during them: OpenHikesUITests/testOne()." "the comparison" \
    && expect_absent "$report" "Across the views that changed" "the comparison" \
    && expect_absent "$report" "| OpenHikesUITests/testOne() | MapScreenAlerts | 2 | 0 |" "the comparison"; then
    pass
fi

# A closure SwiftUI runs for the app — a ScrollViewReader's — is counted
# against SwiftUI's own view, so the one way to see it is to keep them.
STUB_TRACE_DIR="$trace_fixture" \
    run_script "render-trace --all-modules keeps SwiftUI's own views in the report" \
        "$render_trace" --report "$trace_run" --all-modules
report="$(cat "$trace_run/report.md" 2>/dev/null || true)"
if expect_status 0 \
    && expect_contains "$report" "9 bodies of every view" "the report" \
    && expect_contains "$report" "| MainMenuItemHost.RootView | 1 | 0.5 |" "the per-view table" \
    && expect_contains "$report" "| Color | 1 |" "the per-view table"; then
    pass
fi

# A full run's per-view table is more than a pipe holds, and the summary printed
# after the report is its first lines, so a reader that left early would fail
# the writer. Four thousand views, one body each, all at launch.
wide_fixture="$work/render-trace-wide"
mkdir -p "$wide_fixture/run/render.trace" "$wide_fixture/run/run.xcresult"
cp "$trace_fixture/toc.xml" "$trace_fixture/os-signpost.xml" \
    "$trace_fixture/tests.json" "$trace_fixture/activities.json" "$wide_fixture/"
{
    # The declaration, the root and the first three tracepoints, which name
    # the thread, the two qualifiers, the signpost and the module that every
    # one after them refers to.
    sed -n '1,5p' "$trace_fixture/kdebug.xml"
    for (( view = 1; view <= 4000; view++ )); do
        printf '<row><event-time id="%d" fmt="00:01.600.000">%d</event-time><thread ref="2"/><sentinel/><kdebug-class ref="6"/><kdebug-subclass ref="7"/><kdebug-code ref="8"/><kdebug-func ref="9"/><kdebug-arg ref="10"/><kdebug-arg id="%d" fmt="0x%x">%d</kdebug-arg><kdebug-arg ref="12"/></row>\n' \
            $(( view * 3 + 100 )) $(( 1600000000 + view * 1000 )) $(( view * 3 + 101 )) "$view" "$view"
        printf '<row><event-time id="%d" fmt="00:01.600.000">%d</event-time><thread ref="2"/><sentinel/><kdebug-class ref="6"/><kdebug-subclass ref="7"/><kdebug-code ref="8"/><kdebug-func ref="16"/><kdebug-arg ref="10"/></row>\n' \
            $(( view * 3 + 102 )) $(( 1600000500 + view * 1000 ))
    done
    echo '</node></trace-query-result>'
} > "$wide_fixture/kdebug.xml"
{
    # Through the module's name, the first in the table.
    sed -n '1,3p' "$trace_fixture/kdebug-strings.xml"
    for (( view = 1; view <= 4000; view++ )); do
        printf '<row><event-time ref="1"/><raw-string id="%d" fmt="WideView%04d">WideView%04d</raw-string><kdebug-string id="%d" fmt="0x%x">%d</kdebug-string></row>\n' \
            $(( view * 2 + 100 )) "$view" "$view" $(( view * 2 + 101 )) "$view" "$view"
    done
    echo '</node></trace-query-result>'
} > "$wide_fixture/kdebug-strings.xml"
STUB_TRACE_DIR="$wide_fixture" \
    run_script "render-trace prints the head of a table longer than a pipe holds, and passes" \
        "$render_trace" --report "$wide_fixture/run"
summary="$(printf '%s\n' "$output" | sed -n '/^## Every test, by view/,$p')"
if expect_status 0 \
    && expect_contains "$(cat "$wide_fixture/run/report.md" 2>/dev/null || true)" "| WideView4000 | 1 |" "the report" \
    && expect_contains "$summary" "| View | Bodies | ms |" "the summary printed"; then
    if [[ "$(printf '%s\n' "$summary" | wc -l | tr -d ' ')" == 24 ]]; then
        pass
    else
        fail "the summary is not the heading and 23 lines of the table" "$summary"
    fi
fi

# Each table reaches the report through a pipe as `xctrace` writes it, so a
# failed export arrives as a table that ends before it began. The report
# still names the table and passes on what the tool said.
STUB_TRACE_DIR="$trace_fixture" STUB_TRACE_EXPORT_FAIL=kdebug \
    run_script "render-trace names the export that failed and what the tool said" \
        "$render_trace" --report "$filtered_run"
if expect_status 1 \
    && expect_contains "$output" "export of kdebug" "the error" \
    && expect_contains "$output" "Export failed: the stand-in table could not be read" "the error" \
    && expect_absent "$output" "Report:" "the output"; then
    pass
fi

# The report reads each table by its schema's name, and an export gives every
# table of that name, so the package has to ask for each the report reads, and
# for each once: a second would have every event counted twice.
current="the render-trace instrument records each table the report reads, once"
instrument_package="$repository_root/Scripts/lib/render-trace.instrpkg"
recorded_tables="$(sed -n 's:.*<schema-ref>\(.*\)</schema-ref>.*:\1:p' "$instrument_package" | sort)"
read_tables="$(sed -n 's/.*Export("\([a-z-]*\)", of:.*/\1/p' "$repository_root/Scripts/lib/render-trace-report.swift" | sort)"
if ! xmllint --noout "$instrument_package" 2>/dev/null; then
    fail "the package is not well-formed XML"
elif [[ -n "$read_tables" && "$recorded_tables" == "$read_tables" ]]; then
    pass
else
    fail "the package and the report disagree on the tables" "$(diff <(printf '%s\n' "$read_tables") <(printf '%s\n' "$recorded_tables") || true)"
fi

run_script "render-trace refuses to run without being told what to run" \
    "$render_trace" --device "iPhone 17 Pro"
if expect_status 2 \
    && expect_contains "$output" "Name what to run" "the error" \
    && expect_absent "$calls" "xctrace" "the recorded calls"; then
    pass
fi

run_script "render-trace --report refuses a test selection it would ignore" \
    "$render_trace" --report "$trace_run" --test testOne
if expect_status 2 && expect_contains "$output" "does not take a test selection" "the error"; then
    pass
fi

run_script "render-trace --report refuses a directory that holds no recording" \
    "$render_trace" --report "$work"
if expect_status 2 && expect_contains "$output" "holds no render.trace and run.xcresult" "the error"; then
    pass
fi

run_script "render-trace refuses a baseline that is not there" \
    "$render_trace" --report "$trace_run" --baseline "$work/no-such.tsv"
if expect_status 2 && expect_contains "$output" "No baseline at" "the error"; then
    pass
fi

# A second recording on a machine fails to start, but only after posting the
# notice the script waits for, so a process that reads as a recording, here a
# stand-in, is refused before anything runs.
(exec -a "xctrace record --stand-in" sleep 60) &
stand_in=$!
STUB_DEVICES="$work/devices-two-booted.txt" \
    run_script "render-trace refuses to start while another recording holds the machine" \
        "$render_trace" --test "$recording_test" --device "iPhone 17 Pro" --output "$work/second-recording"
kill "$stand_in" 2>/dev/null || true
wait "$stand_in" 2>/dev/null || true
if expect_status 1 \
    && expect_contains "$output" "Another Instruments recording is running" "the error" \
    && expect_absent "$calls" "xcodebuild" "the recorded calls"; then
    pass
fi

# Setting the log to keep SwiftUI's signposts rewrites the rest of what it was
# told about SwiftUI, so whatever was there is put back as it was, here by a
# recording that never starts.
simulator_home="$work/simulator-home"
log_settings="$simulator_home/Library/Preferences/Logging/Subsystems/com.apple.SwiftUI.plist"
mkdir -p "$(dirname "$log_settings")"
printf 'level debug, oversize messages on\n' > "$log_settings"
cp "$log_settings" "$work/log-settings-before"
STUB_DEVICES="$work/devices-two-booted.txt" STUB_SIMULATOR_HOME="$simulator_home" STUB_NO_RECORDING=1 \
    run_script "render-trace puts the simulator's own SwiftUI log settings back" \
        "$render_trace" --test "$recording_test" --device "iPhone 17 Pro" --output "$work/log-settings-kept"
if expect_status 1 \
    && expect_contains "$output" "Instruments stopped before it began recording" "the error" \
    && expect_contains "$calls" "log config --subsystem com.apple.SwiftUI --mode signpost-persisted:on" "the recorded calls"; then
    if cmp -s "$log_settings" "$work/log-settings-before"; then
        pass
    else
        fail "the settings are not what they were" "$(cat "$log_settings" 2>&1 || true)"
    fi
fi
rm -f "$log_settings"
STUB_DEVICES="$work/devices-two-booted.txt" STUB_SIMULATOR_HOME="$simulator_home" STUB_NO_RECORDING=1 \
    run_script "render-trace leaves no SwiftUI log settings on a simulator that had none" \
        "$render_trace" --test "$recording_test" --device "iPhone 17 Pro" --output "$work/log-settings-none"
if expect_status 1 \
    && expect_contains "$calls" "log config --subsystem com.apple.SwiftUI --mode signpost-persisted:on" "the recorded calls"; then
    if [[ ! -e "$log_settings" ]]; then
        pass
    else
        fail "the recording left its settings behind" "$(cat "$log_settings")"
    fi
fi

# An earlier run's directory is refused before Instruments is started.
STUB_DEVICES="$work/devices-two-booted.txt" \
    run_script "render-trace refuses an output that already holds a recording" \
        "$render_trace" --test "$recording_test" --device "iPhone 17 Pro" --output "$trace_run"
if expect_status 2 \
    && expect_contains "$output" "already holds a recording" "the error" \
    && expect_absent "$calls" "xctrace record" "the recorded calls" \
    && expect_absent "$calls" "xcodebuild" "the recorded calls"; then
    pass
fi

echo "Superseded run cancellation"

cancel_runs="$repository_root/Scripts/cancel-branch-runs.sh"
cancel_branch="fix/weather-badge-under-area-search"

# What `gh run list` prints for a branch whose pull request has just merged: a
# run still waiting for a macOS runner, one already building, and the pass that
# reported the pull request green.
cat > "$work/gh-runs-merged.tsv" <<'EOF'
41017637698	queued	pull_request	2026-10-29T21:40:12Z	CI
41017637709	in_progress	pull_request	2026-10-29T21:40:12Z	CodeQL
41017600000	completed	pull_request	2026-10-29T21:02:51Z	CI
EOF

: > "$work/gh-runs-none.tsv"

STUB_GH_RUNS="$work/gh-runs-merged.tsv" \
    run_script "cancel-branch-runs takes down the queued and the building work" \
        "$cancel_runs" --branch "$cancel_branch"
if expect_status 0 \
    && expect_contains "$calls" "repo view --json" "the recorded calls" \
    && expect_contains "$calls" "run cancel 41017637698" "the recorded calls" \
    && expect_contains "$calls" "run cancel 41017637709" "the recorded calls" \
    && expect_absent "$calls" "run cancel 41017600000" "the recorded calls" \
    && expect_contains "$output" "Cancelled CI run 41017637698" "the report" \
    && expect_contains "$calls" "--branch $cancel_branch" "the recorded calls"; then
    pass
fi

# A queued run on the default branch is the only thing that will say whether
# that commit compiles.
STUB_GH_RUNS="$work/gh-runs-merged.tsv" \
    run_script "cancel-branch-runs refuses the default branch" \
        "$cancel_runs" --branch main
if expect_status 2 \
    && expect_contains "$output" "default branch" "the error" \
    && expect_absent "$calls" "run list" "the recorded calls" \
    && expect_absent "$calls" "run cancel" "the recorded calls"; then
    pass
fi

# A default branch that is not called main is still the default branch.
STUB_GH_DEFAULT_BRANCH=trunk STUB_GH_RUNS="$work/gh-runs-merged.tsv" \
    run_script "cancel-branch-runs refuses whatever the default branch is called" \
        "$cancel_runs" --branch trunk
if expect_status 2 \
    && expect_contains "$output" "default branch" "the error" \
    && expect_absent "$calls" "run cancel" "the recorded calls"; then
    pass
fi

STUB_GH_RUNS="$work/gh-runs-none.tsv" \
    run_script "cancel-branch-runs says so when nothing was left to cancel" \
        "$cancel_runs" --branch "$cancel_branch"
if expect_status 0 \
    && expect_contains "$output" "Nothing was left to cancel" "the report" \
    && expect_absent "$calls" "run cancel" "the recorded calls"; then
    pass
fi

# What it lists when a closed pull request's cleanup is the caller: that run
# carries the pull request's head branch, so it is on the list, newest and in
# progress. (A `delete` event's run carries the default branch, so it is never
# listed; when it is the caller, it is this run that it finds, waiting.)
cat > "$work/gh-runs-cleanup.tsv" <<'EOF'
101	in_progress	pull_request	2026-10-30T07:41:01Z	Cancel superseded runs
100	queued	pull_request	2026-10-30T07:12:40Z	CI
99	in_progress	pull_request	2026-10-30T07:12:40Z	CodeQL
EOF

# Cancelled first, the cleanup would be stopped before it sent the cancels
# behind it, and a merge that keeps its branch has no `delete` to send them.
STUB_GH_RUNS="$work/gh-runs-cleanup.tsv" \
    run_script "cancel-branch-runs spares the workflow that calls it" \
        "$cancel_runs" --branch "$cancel_branch" \
        --spare-workflow "Cancel superseded runs"
if expect_status 0 \
    && expect_absent "$calls" "run cancel 101" "the recorded calls" \
    && expect_contains "$calls" "run cancel 100" "the recorded calls" \
    && expect_contains "$calls" "run cancel 99" "the recorded calls"; then
    pass
fi

run_script "cancel-branch-runs needs a value with --spare-workflow" \
    "$cancel_runs" --branch "$cancel_branch" --spare-workflow
if expect_status 2 \
    && expect_contains "$output" "Missing value" "the error" \
    && expect_absent "$calls" "gh" "the recorded calls"; then
    pass
fi

# A release is somebody's deliberate request, so merging its branch must not
# take it down. A reopened pull request's checks start after the close and carry
# the same branch.
cat > "$work/gh-runs-kept.tsv" <<'EOF'
300	queued	pull_request	2026-10-30T08:00:05Z	CI
299	in_progress	workflow_dispatch	2026-10-30T07:30:00Z	TestFlight
298	queued	pull_request	2026-10-30T07:12:40Z	CI
EOF

STUB_GH_RUNS="$work/gh-runs-kept.tsv" \
    run_script "cancel-branch-runs leaves a dispatched run and a reopened pull request's alone" \
        "$cancel_runs" --branch "$cancel_branch" \
        --created-before 2026-10-30T07:59:58Z
if expect_status 0 \
    && expect_absent "$calls" "run cancel 300" "the recorded calls" \
    && expect_absent "$calls" "run cancel 299" "the recorded calls" \
    && expect_contains "$calls" "run cancel 298" "the recorded calls"; then
    pass
fi

run_script "cancel-branch-runs rejects a time that is not GitHub's spelling" \
    "$cancel_runs" --branch "$cancel_branch" --created-before "30 Oct 2026 08:00"
if expect_status 2 \
    && expect_contains "$output" "UTC time" "the error" \
    && expect_absent "$calls" "gh" "the recorded calls"; then
    pass
fi

# --repo has to reach `gh repo view` by name, because that subcommand ignores
# GH_REPO and would read the checkout's own default branch.
STUB_GH_RUNS="$work/gh-runs-none.tsv" \
    run_script "cancel-branch-runs reads the default branch of the repository it is given" \
        "$cancel_runs" --branch "$cancel_branch" --repo octo/elsewhere
if expect_status 0 \
    && expect_contains "$calls" "repo view octo/elsewhere --json" "the recorded calls"; then
    pass
fi

# A run can finish between the listing and the cancel. gh words the API's 409
# without its code, and that sentence is not a failure.
STUB_GH_RUNS="$work/gh-runs-merged.tsv" STUB_GH_CONFLICT=41017637709 \
    STUB_GH_COMPLETED=41017637709 \
    run_script "cancel-branch-runs reads gh's 409 as the run having finished under it" \
        "$cancel_runs" --branch "$cancel_branch"
if expect_status 0 \
    && expect_contains "$output" "had already finished" "the report" \
    && expect_contains "$output" "Cancelled CI run 41017637698" "the report"; then
    pass
fi

# The first cleanup's cancel can still be tearing a run down when the second
# reaches it: answered the same way, though it reads in progress.
STUB_GH_RUNS="$work/gh-runs-merged.tsv" STUB_GH_CONFLICT=41017637709 \
    run_script "cancel-branch-runs reads gh's 409 on a run still stopping as nothing to do" \
        "$cancel_runs" --branch "$cancel_branch"
if expect_status 0 \
    && expect_contains "$output" "had already finished" "the report"; then
    pass
fi

# Should gh ever word that answer differently, the run's own status still says
# it finished.
STUB_GH_RUNS="$work/gh-runs-merged.tsv" STUB_GH_CANCEL_REFUSES=41017637709 \
    STUB_GH_COMPLETED=41017637709 \
    run_script "cancel-branch-runs reads a failed cancel of a completed run as finished" \
        "$cancel_runs" --branch "$cancel_branch"
if expect_status 0 \
    && expect_contains "$calls" "run view 41017637709" "the recorded calls" \
    && expect_contains "$output" "had already finished" "the report"; then
    pass
fi

# Anything else a cancel reports is a refusal, and the queue is still full.
STUB_GH_RUNS="$work/gh-runs-merged.tsv" STUB_GH_CANCEL_REFUSES=41017637698 \
    run_script "cancel-branch-runs fails on a refused cancel" \
        "$cancel_runs" --branch "$cancel_branch"
if expect_status 1 \
    && expect_contains "$output" "403" "the error" \
    && expect_contains "$calls" "run view 41017637698" "the recorded calls" \
    && expect_contains "$calls" "run cancel 41017637709" "the recorded calls"; then
    pass
fi

STUB_GH_RUNS="$work/gh-runs-merged.tsv" \
    run_script "cancel-branch-runs cancels nothing on a dry run" \
        "$cancel_runs" --branch "$cancel_branch" --dry-run
if expect_status 0 \
    && expect_contains "$output" "Would cancel CI run 41017637698" "the report" \
    && expect_absent "$calls" "run cancel" "the recorded calls"; then
    pass
fi

run_script "cancel-branch-runs needs a branch" "$cancel_runs"
if expect_status 2 \
    && expect_contains "$output" "no branch given" "the error" \
    && expect_absent "$calls" "gh" "the recorded calls"; then
    pass
fi

run_script "cancel-branch-runs needs a value with --branch" "$cancel_runs" --branch
if expect_status 2 \
    && expect_contains "$output" "Missing value" "the error" \
    && expect_absent "$calls" "gh" "the recorded calls"; then
    pass
fi

run_script "cancel-branch-runs rejects an option it does not understand" \
    "$cancel_runs" --branch "$cancel_branch" --force
if expect_status 2 \
    && expect_contains "$output" "unknown option" "the error" \
    && expect_absent "$calls" "gh" "the recorded calls"; then
    pass
fi

run_script "cancel-branch-runs rejects a limit that is not a count" \
    "$cancel_runs" --branch "$cancel_branch" --limit none
if expect_status 2 \
    && expect_contains "$output" "positive whole number" "the error" \
    && expect_absent "$calls" "gh" "the recorded calls"; then
    pass
fi

echo "Trail squares, vector extras, offline areas and the tile server's archives"

# What trail-cells.sh hands osmium, and what the tool it compiles makes of the
# answer, is asserted against an extract small enough to read: eight relations
# and five ways, written out below as OPL. The tool is compiled into the work
# directory.
trail_cells="$repository_root/Scripts/trail-cells.sh"
cells_work="$work/trail-cells"
mkdir -p "$cells_work"
export OPENHIKES_TRAIL_CELLS_BUILD="$cells_work/tool"
: > "$cells_work/extract.osm.pbf"
# No case here may reach CloudKit, and a key is the one thing that would let
# one: an upload's dry run with a key reads the real database. So all six names
# are cleared, and a case that is about a key sets its own.
unset OPENHIKES_CLOUDKIT_KEY_ID OPENHIKES_CLOUDKIT_KEY_FILE \
    OPENHIKES_CLOUDKIT_KEY_ID_DEVELOPMENT OPENHIKES_CLOUDKIT_KEY_FILE_DEVELOPMENT \
    OPENHIKES_CLOUDKIT_KEY_ID_PRODUCTION OPENHIKES_CLOUDKIT_KEY_FILE_PRODUCTION

# One relation of each kind the build tells apart. The first is filed, and its
# name carries every character OPL escapes; the last is filed elsewhere, so the
# build has two squares to write.
{
    printf '%s\n' 'r100 Tname=Near%20%Loop%2c%%20%east%20%%3d%%20%west%20%%40%%20%100%25%,route=hiking,type=route Mw10@,w11@forward,n5@guidepost'
    printf '%s\n' 'r101 Tname=Runs%20%Out,route=hiking Mw11@,w12@'
    printf '%s\n' 'r102 Troute=hiking Mw10@'
    printf '%s\n' 'r103 Tname=A%20%Stage,route=foot Mw10@'
    printf '%s\n' 'r104 Tname=Long%20%Way,route=hiking Mw13@'
    printf 'r105 Tname=Crowd,route=hiking M'
    for (( member = 0; member < 499; member++ )); do printf 'w10@,'; done
    printf 'w10@\n'
    printf '%s\n' 'r106 Tname=Of%20%Stages,route=hiking Mr100@'
    printf '%s\n' 'r107 Tname=Elsewhere,route=hiking Mw14@'
} > "$cells_work/relations.opl"
# Way 12 has a node the extract holds no position for, as a way that crosses
# out of a regional extract does; way 13 is thirty-three kilometres long.
cat > "$cells_work/ways.opl" <<'EOF'
w10 Thighway=path Nn1x12.97y47.62,n2x12.9750006y47.6240004
w11 Thighway=path Nn2x12.9750006y47.6240004,n3x12.98y47.628
w12 Thighway=path Nn3x12.98y47.628,n4xy
w13 Thighway=track Nn1x12.97y47.62,n6x12.97y47.92
w14 Thighway=path Nn7x14y46,n8x14.01y46.01
EOF
export STUB_OSMIUM_RELATIONS="$cells_work/relations.opl"
export STUB_OSMIUM_WAYS="$cells_work/ways.opl"
export STUB_OSMIUM_TIMESTAMP="2026-11-12T21:23:05Z"

run_script "trail-cells build needs a value with --out" \
    "$trail_cells" build "$cells_work/extract.osm.pbf" --out --world
if expect_status 2 && expect_contains "$output" "Missing value for --out" "the error"; then
    if [[ -z "$calls" ]]; then pass; else fail "called something first" "$calls"; fi
fi

run_script "trail-cells build-elevation needs a value with --area" \
    "$trail_cells" build-elevation --area --jobs 2
if expect_status 2 && expect_contains "$output" "Missing value for --area" "the error"; then
    if [[ -z "$calls" ]]; then pass; else fail "called something first" "$calls"; fi
fi

cells_squares="$cells_work/squares"
run_script "trail-cells build hands osmium its four steps, asks for positions on the ways, and files what is left" \
    "$trail_cells" build "$cells_work/extract.osm.pbf" --out "$cells_squares" --world
if expect_status 0 \
    && expect_contains "$calls" \
        "osmium tags-filter $cells_work/extract.osm.pbf r/route=hiking -o $cells_squares.work/hiking.osm.pbf --overwrite" \
        "the recorded calls" \
    && expect_contains "$calls" \
        "osmium add-locations-to-ways $cells_squares.work/hiking.osm.pbf --ignore-missing-nodes -o $cells_squares.work/located.osm.pbf --overwrite" \
        "the recorded calls" \
    && expect_contains "$calls" "-t relation -f opl,add_metadata=false -o $cells_squares.work/relations.opl" \
        "the recorded calls" \
    && expect_contains "$calls" "-t way -f opl,add_metadata=false,locations_on_ways=true -o $cells_squares.work/ways.opl" \
        "the recorded calls" \
    && expect_contains "$calls" "osmium fileinfo -g header.option.osmosis_replication_timestamp" "the recorded calls" \
    && expect_contains "$output" "Read 8 relations." "the summary" \
    && expect_contains "$output" "left out 1 not tagged route=hiking" "the summary" \
    && expect_contains "$output" "left out 1 without a name" "the summary" \
    && expect_contains "$output" "left out 1 with too many members" "the summary" \
    && expect_contains "$output" "left out 1 with no member ways" "the summary" \
    && expect_contains "$output" "left out 1 running out of the extract" "the summary" \
    && expect_contains "$output" "left out 1 wider than a day hike" "the summary" \
    && expect_contains "$output" "Filed 2 routes (6 points) in 2 squares" "the summary" \
    && expect_contains "$output" "Marked complete" "the summary"; then
    if [[ -e "$cells_squares.work" ]]; then
        fail "the working files were left behind"
    elif [[ "$(ls "$cells_squares/cells")" != $'trails1_544_776.cell\ntrails1_550_771.cell' ]]; then
        fail "the squares are not the two the routes are in" "$(ls "$cells_squares/cells")"
    else
        pass
    fi
fi

# What the app's decoder is held to as well, in TrailCellFileTests: the two
# ways in member order with their roles, OpenStreetMap's seventh decimal
# rounded away, and the name with its escapes undone.
cells_expected='{"relations":[{"id":100,"tags":{"name":"Near Loop, east = west @ 100%","route":"hiking","type":"route"},"ways":[{"points":[[47620000,12970000],[47624000,12975001]],"role":""},{"points":[[47624000,12975001],[47628000,12980000]],"role":"forward"}]}],"scale":1000000}'
run_script "trail-cells inspect reads back the route the square was built from" \
    "$trail_cells" inspect "$cells_squares/cells/trails1_550_771.cell" --json
if expect_status 0; then
    if [[ "$output" == "$cells_expected" ]]; then
        pass
    else
        fail "the square does not hold the route" "$output"
    fi
fi

current="trail-cells build records what the squares cover and when the data was current"
cells_manifest="$(cat "$cells_squares/manifest.json")"
if expect_contains "$cells_manifest" '"complete" : true' "the manifest" \
    && expect_contains "$cells_manifest" '"osmTimestamp" : "2026-11-12T21:23:05Z"' "the manifest" \
    && expect_contains "$cells_manifest" '"routeCount" : 2' "the manifest"; then
    pass
fi

# The hiking-routes layer's build keeps every hiking relation, named or not,
# long or not, with its ways each once — way 12 has no position. Its extract
# is the day hikes' and four relations more, for the two things only it
# decides. A way is filed under the topmost relations it is part of: way 14
# is a stage of a national trail, which is the trail and not one more route,
# and the trail is part of an E-path, which is one more, so the way is the
# trail's, the E-path's and the unmarked route's, and international enough
# for the overview. A route that is only proposed is not filed at all, and nor
# is a network of the trail's own network that lists it: a network gathers
# routes and is not one, and taken for one it would be the trail's topmost
# relation, and the trail's name and sign would go. The ways with no network
# on them are too local for a country's view, so the region level has way
# 14's square alone.
{
    cat "$cells_work/relations.opl"
    printf '%s\n' 'r108 Tname=Trail,network=nwn,route=hiking,type=superroute Mr109@'
    printf '%s\n' 'r109 Tname=Stage,network=nwn,ref=S1,route=hiking Mw14@'
    printf '%s\n' 'r110 Tname=E-Path,network=iwn,ref=E1,route=hiking,type=superroute Mr108@'
    printf '%s\n' 'r111 Tname=Planned,ref=P1,route=hiking,state=proposed Mw14@'
    printf '%s\n' 'r112 Tname=Every%20%Trail,network=nwn,route=hiking,type=network Mr108@'
} > "$cells_work/routes-relations.opl"
routes_squares="$cells_work/routes"
STUB_OSMIUM_RELATIONS="$cells_work/routes-relations.opl" \
    run_script "trail-cells build-routes files every hiking route's ways at each level of detail" \
    "$trail_cells" build-routes "$cells_work/extract.osm.pbf" --out "$routes_squares" --world
routes_expected_files=$'routes1_z10_136_194.cell\nroutes1_z12_272_388.cell\nroutes1_z12_275_385.cell\nroutes1_z14_544_776.cell\nroutes1_z14_550_771.cell\nroutes1_z14_551_771.cell\nroutes1_z7_34_48.cell'
if expect_status 0 \
    && expect_contains "$calls" \
        "osmium tags-filter $cells_work/extract.osm.pbf r/route=hiking -o $routes_squares.work/hiking.osm.pbf --overwrite" \
        "the recorded calls" \
    && expect_contains "$output" "Read 13 relations: 10 hiking routes, 4 ways and 8 points." "the summary" \
    && expect_contains "$output" "overview (zoom 7 on): 1 squares" "the summary" \
    && expect_contains "$output" "region (zoom 10 on): 1 squares" "the summary" \
    && expect_contains "$output" "detail (zoom 14 on): 3 squares" "the summary" \
    && expect_contains "$output" "Marked complete" "the summary"; then
    routes_manifest="$(cat "$routes_squares/routes-manifest.json")"
    if [[ "$(ls "$routes_squares/cells")" != "$routes_expected_files" ]]; then
        fail "the squares are not the ones the ways are in" "$(ls "$routes_squares/cells")"
    elif [[ "$routes_manifest" != *'"kind" : "routes"'* || "$routes_manifest" != *'"complete" : true'* ]]; then
        fail "the manifest does not say it is the layer's, or that it is the world" "$routes_manifest"
    elif [[ -e "$routes_squares/manifest.json" ]]; then
        # The one name a tool from before the layer reads: it would take
        # these squares for the day hikes', and delete every one of theirs.
        fail "the layer's manifest was written where the day hikes' goes"
    else
        pass
    fi
fi

# Ways 10 and 11 and the first of way 13's two squares: six routes — the
# relation that holds the loop as a stage among them, because neither names a
# network — a path four of them share drawn once, and the way that crosses
# the edge carried whole into both squares it touches.
run_script "trail-cells inspect reads a hiking-routes square" \
    "$trail_cells" inspect "$routes_squares/cells/routes1_z14_550_771.cell"
if expect_status 0 \
    && expect_contains "$output" "scale 1000000, 6 routes, 3 lines, 6 points" "the square"; then
    pass
fi

run_script "trail-cells build-routes files a stage under the routes it is a stage of, and no proposed route or network" \
    "$trail_cells" inspect "$routes_squares/cells/routes1_z14_544_776.cell"
if expect_status 0 \
    && expect_contains "$output" "scale 1000000, 3 routes, 1 lines, 2 points" "the square" \
    && expect_contains "$output" $'107\t-\t-\tElsewhere' "the square" \
    && expect_contains "$output" $'108\tnwn\t-\tTrail' "the square" \
    && expect_contains "$output" $'110\tiwn\tE1\tE-Path' "the square"; then
    if [[ "$output" == *Stage* || "$output" == *Planned* || "$output" == *"Every Trail"* ]]; then
        fail "the stage, the proposed route or the network was filed as a route of its own" "$output"
    else
        pass
    fi
fi

# The same square as JSON: the line once, at the most important network among
# its routes, with OpenStreetMap's own tags on each route and nothing else.
routes_expected='{"lines":[{"network":"international","points":[[46000000,14000000],[46010000,14010000]],"routes":[0,1,2]}],"routes":[{"id":107,"tags":{"name":"Elsewhere"}},{"id":108,"tags":{"name":"Trail","network":"nwn"}},{"id":110,"tags":{"name":"E-Path","network":"iwn","ref":"E1"}}],"scale":1000000}'
run_script "trail-cells inspect writes a hiking-routes square as JSON when asked" \
    "$trail_cells" inspect "$routes_squares/cells/routes1_z14_544_776.cell" --json
if expect_status 0; then
    if [[ "$output" == "$routes_expected" ]]; then
        pass
    else
        fail "the square is not the JSON it holds" "$output"
    fi
fi

# A way across the date line, as OpenStreetMap writes one: from 179.9° to
# −179.9° where the line crosses Fiji, with a node either side of it. Read as
# plain numbers its middle step runs round the world and is filed in every
# column. Read the short way, it is in the column either side of ±180° at each
# level, and the line is straight, so a level that simplifies keeps its two ends
# alone.
printf '%s\n' 'r200 Tname=Date%20%Line,network=nwn,route=hiking,type=route Mw200@' \
    > "$cells_work/dateline-relations.opl"
printf '%s\n' 'w200 Thighway=path Nn200x179.9y-16.8,n201x179.95y-16.8,n202x-179.95y-16.8,n203x-179.9y-16.8' \
    > "$cells_work/dateline-ways.opl"
dateline_squares="$cells_work/dateline"
STUB_OSMIUM_RELATIONS="$cells_work/dateline-relations.opl" STUB_OSMIUM_WAYS="$cells_work/dateline-ways.opl" \
    run_script "trail-cells build-routes files a way across the date line either side of it, and nowhere else" \
    "$trail_cells" build-routes "$cells_work/extract.osm.pbf" --out "$dateline_squares" --world
dateline_expected_files=$'routes1_z10_73_0.cell\nroutes1_z10_73_359.cell\nroutes1_z12_146_0.cell\nroutes1_z12_146_719.cell\nroutes1_z14_292_0.cell\nroutes1_z14_292_1439.cell\nroutes1_z7_18_0.cell\nroutes1_z7_18_89.cell'
if expect_status 0 \
    && expect_contains "$output" "overview (zoom 7 on): 2 squares" "the summary" \
    && expect_contains "$output" "region (zoom 10 on): 2 squares" "the summary" \
    && expect_contains "$output" "area (zoom 12 on): 2 squares" "the summary" \
    && expect_contains "$output" "detail (zoom 14 on): 2 squares" "the summary"; then
    dateline_files="$(ls "$dateline_squares/cells")"
    if [[ "$dateline_files" == *routes1_z14_292_720.cell* || "$dateline_files" == *routes1_z7_18_45.cell* ]]; then
        fail "the way was filed at Greenwich" "$dateline_files"
    elif [[ "$dateline_files" != "$dateline_expected_files" ]]; then
        fail "the squares are not the column either side of the line at each level" "$dateline_files"
    else
        pass
    fi
fi

# Each side's square holds the steps that touch it as they are written, the
# one across the line among them, as a square holds any step across its edge.
dateline_route='"routes":[0]}],"routes":[{"id":200,"tags":{"name":"Date Line","network":"nwn"}}],"scale":1000000}'
dateline_west='{"lines":[{"network":"national","points":[[-16800000,179900000],[-16800000,179950000],[-16800000,-179950000]],'
dateline_east='{"lines":[{"network":"national","points":[[-16800000,179950000],[-16800000,-179950000],[-16800000,-179900000]],'
run_script "trail-cells build-routes keeps the step across the date line in the square west of it" \
    "$trail_cells" inspect "$dateline_squares/cells/routes1_z14_292_1439.cell" --json
if expect_status 0; then
    if [[ "$output" == "$dateline_west$dateline_route" ]]; then
        pass
    else
        fail "the square does not hold the way up to and across the line" "$output"
    fi
fi

run_script "trail-cells build-routes keeps the step across the date line in the square east of it" \
    "$trail_cells" inspect "$dateline_squares/cells/routes1_z14_292_0.cell" --json
if expect_status 0; then
    if [[ "$output" == "$dateline_east$dateline_route" ]]; then
        pass
    else
        fail "the square does not hold the way across the line and on" "$output"
    fi
fi

run_script "trail-cells build-routes simplifies a way across the date line as the ground it covers" \
    "$trail_cells" inspect "$dateline_squares/cells/routes1_z7_18_89.cell"
if expect_status 0 \
    && expect_contains "$output" "scale 10000, 1 routes, 1 lines, 2 points" "the square"; then
    pass
fi

# The layer's squares are planned against the layer's own manifest: an empty
# database means every square is sent and nothing of the day hikes' is read.
printf '%s\n' '{ "manifestExists": false, "complete": false, "listed": [], "digests": {} }' \
    > "$cells_work/routes-remote.json"
run_script "trail-cells upload plans the hiking-routes layer's squares under its own manifest" \
    "$trail_cells" upload "$routes_squares" --environment development --dry-run --against "$cells_work/routes-remote.json"
if expect_status 0 \
    && expect_contains "$output" \
        "iCloud.tappium.com.OpenHikes, development, routes1_manifest: 7 squares to upload, 0 to delete, 0 unchanged." \
        "the plan"; then
    pass
fi

# The places' build files what a place search would have been handed: a node
# of any kind, and a way or a relation only of a kind mapped as an area. Node 4
# is a guidepost and node 5 has no tags; way 11 is a car park drawn as an area,
# which the search asks for as nodes alone; node 7 has no position, way 12 runs
# out of the extract, and so does relation 44's one node; relation 41 is a
# route. The hut is placed at
# the middle of its outline's box, the multipolygon hut at the middle of its two
# ways' boxes, the campsite relation 42 by its two untagged nodes alone and 43
# by its fence and its node together, as Overpass's `out center` places them.
# Way 16 crosses 13°E, so it is filed under the squares on both sides. A tag no
# place is read from is left behind.
cat > "$cells_work/place-nodes.opl" <<'PLACES'
n1 Tele=2522,name=Hoher%20%Goell,natural=peak,source=survey x13.0670457 y47.5937383
n2 Tnatural=spring x12.97 y47.62
n3 Tamenity=parking x12.98 y47.63
n4 Ttourism=information x12.99 y47.64
n5 T x12.9 y47.6
n6 Tnatural=peak x14.5 y46.5
n7 Tnatural=saddle x y
n50 T x13.1 y47.5
n51 T x13.2 y47.52
n52 T x13.3 y47.64
PLACES
cat > "$cells_work/place-ways.opl" <<'PLACES'
w10 Tname=Hut,tourism=alpine_hut Nn20x12.95y47.61,n21x12.96y47.61,n22x12.96y47.62,n20x12.95y47.61
w11 Tamenity=parking Nn23x12.9y47.6,n24x12.91y47.61
w12 Tamenity=shelter Nn25x12.9y47.6,n26xy
w13 Tbuilding=yes Nn30x13.01y47.65,n31x13.03y47.67
w14 Tbuilding=yes Nn32x13.02y47.66,n33x13.04y47.66
w15 Tbarrier=fence Nn34x13.3y47.6,n35x13.31y47.61
w16 Tname=Across,tourism=camp_site Nn36x12.99y47.7,n37x13.01y47.71
PLACES
cat > "$cells_work/place-relations.opl" <<'PLACES'
r40 Ttourism=wilderness_hut,type=multipolygon Mw13@outer,w14@outer
r41 Tname=Loop,route=hiking Mw10@
r42 Ttourism=camp_site,type=site Mn50@,n51@
r43 Ttourism=camp_site,type=site Mw15@perimeter,n52@entrance
r44 Tamenity=shelter,type=site Mn99@
PLACES
places_squares="$cells_work/places"
STUB_OSMIUM_NODES="$cells_work/place-nodes.opl" \
    STUB_OSMIUM_WAYS="$cells_work/place-ways.opl" \
    STUB_OSMIUM_RELATIONS="$cells_work/place-relations.opl" \
    run_script "trail-cells build-places asks osmium for the places the app searches for, and files them where they stand" \
    "$trail_cells" build-places "$cells_work/extract.osm.pbf" --out "$places_squares" --world
place_filters="n/amenity=drinking_water,parking n/natural=peak,saddle,spring n/tourism=viewpoint n/waterway=waterfall"
place_filters+=" nwr/amenity=shelter nwr/tourism=alpine_hut,wilderness_hut,camp_site"
if expect_status 0 \
    && expect_contains "$calls" \
        "osmium tags-filter $cells_work/extract.osm.pbf $place_filters -o $places_squares.work/places.osm.pbf --overwrite" \
        "the recorded calls" \
    && expect_contains "$calls" \
        "osmium add-locations-to-ways $places_squares.work/places.osm.pbf --ignore-missing-nodes --keep-member-nodes" \
        "the recorded calls" \
    && expect_contains "$calls" "-t node -f opl,add_metadata=false -o $places_squares.work/nodes.opl" \
        "the recorded calls" \
    && expect_contains "$output" "Filed 9 places — 4 nodes, 2 ways and 3 relations — in 3 squares" "the summary" \
    && expect_contains "$output" "left out 3 running out of the extract" "the summary" \
    && expect_contains "$output" "filed 1 under more than one square" "the summary" \
    && expect_contains "$output" "Marked complete" "the summary"; then
    places_manifest="$(cat "$places_squares/places-manifest.json")"
    if [[ "$(ls "$places_squares/cells")" != $'places1_136_194.cell\nplaces1_137_192.cell\nplaces1_137_193.cell' ]]; then
        fail "the squares are not the ones the places stand in" "$(ls "$places_squares/cells")"
    elif [[ "$places_manifest" != *'"kind" : "places"'* || "$places_manifest" != *'"routeCount" : 9'* ]]; then
        fail "the manifest does not say it is the places', or how many there are" "$places_manifest"
    elif [[ -e "$places_squares/manifest.json" ]]; then
        fail "the places' manifest was written where the day hikes' goes"
    else
        pass
    fi
fi

# What the app's decoder is held to as well, in PlaceSquareFileTests: by
# element and then by id, OpenStreetMap's seventh decimal rounded away, each
# place's box beside its pin, and only the tags a place is read from. The
# campsite across 13°E is here, west of its own middle.
places_expected='{"places":[{"box":[47620000,12970000,47620000,12970000],"element":"node","id":2,"point":[47620000,12970000],"tags":{"natural":"spring"}},{"box":[47630000,12980000,47630000,12980000],"element":"node","id":3,"point":[47630000,12980000],"tags":{"amenity":"parking"}},{"box":[47610000,12950000,47620000,12960000],"element":"way","id":10,"point":[47615000,12955000],"tags":{"name":"Hut","tourism":"alpine_hut"}},{"box":[47700000,12990000,47710000,13010000],"element":"way","id":16,"point":[47705000,13000000],"tags":{"name":"Across","tourism":"camp_site"}}],"scale":1000000}'
run_script "trail-cells inspect reads back the places a square was built from" \
    "$trail_cells" inspect "$places_squares/cells/places1_137_192.cell" --json
if expect_status 0; then
    if [[ "$output" == "$places_expected" ]]; then
        pass
    else
        fail "the square does not hold the places" "$output"
    fi
fi

run_script "trail-cells build-places places a relation by its member nodes and ways, and keeps a place's name unescaped" \
    "$trail_cells" inspect "$places_squares/cells/places1_137_193.cell"
if expect_status 0 \
    && expect_contains "$output" "scale 1000000, 5 places" "the square" \
    && expect_contains "$output" $'node/1\t47593738 13067046\tHoher Goell' "the square" \
    && expect_contains "$output" $'way/16\t47705000 13000000\tAcross' "the square" \
    && expect_contains "$output" $'relation/40\t47660000 13025000\t' "the square" \
    && expect_contains "$output" $'relation/42\t47510000 13150000\t' "the square" \
    && expect_contains "$output" $'relation/43\t47620000 13305000\t' "the square" \
    && expect_absent "$output" "relation/44" "the square" \
    && expect_absent "$output" "survey" "the square"; then
    pass
fi

run_script "trail-cells upload plans the places' squares under their own manifest" \
    "$trail_cells" upload "$places_squares" --environment development --dry-run --against "$cells_work/routes-remote.json"
if expect_status 0 \
    && expect_contains "$output" \
        "iCloud.tappium.com.OpenHikes, development, places1_manifest: 3 squares to upload, 0 to delete, 0 unchanged." \
        "the plan"; then
    pass
fi

# The trail graph's build files every trail that may be walked, whole, with its
# nodes' ids, under every square its box touches, and names it after the first
# hiking route it is part of. Way 301 is private, way 303 is a road, which only
# the maker routes over, and way 304 runs out of the extract; way 302 reaches
# west over a square's edge, so it is filed under both squares, and a cycle
# route names nothing.
cat > "$cells_work/graph-relations.opl" <<'GRAPH'
r200 Tname=Zugspitzweg,route=hiking Mw300@,w301@
r201 Tname=Alpine%20%Route,route=hiking Mw300@
r202 Tref=E4,route=hiking Mw302@
r203 Tname=Velo,route=bicycle Mw300@
GRAPH
cat > "$cells_work/graph-ways.opl" <<'GRAPH'
w300 Thighway=path,name=Local%20%Path,surface=gravel,source=survey Nn1x12.86y47.63,n2x12.86y47.631
w301 Thighway=track,access=private Nn2x12.86y47.631,n3x12.87y47.632
w302 Thighway=footway,access=private,foot=designated Nn3x12.87y47.632,n4x12.65y47.632
w303 Thighway=residential Nn5x12.86y47.63,n6x12.861y47.63
w304 Thighway=path Nn7xy,n8x12.86y47.63
GRAPH
graph_squares="$cells_work/graph"
STUB_OSMIUM_WAYS="$cells_work/graph-ways.opl" \
    STUB_OSMIUM_RELATIONS="$cells_work/graph-relations.opl" \
    run_script "trail-cells build-graph asks osmium for the trails and the hiking routes, and files every trail it may walk" \
    "$trail_cells" build-graph "$cells_work/extract.osm.pbf" --out "$graph_squares" --world
if expect_status 0 \
    && expect_contains "$calls" \
        "osmium tags-filter $cells_work/extract.osm.pbf r/route=hiking w/highway=bridleway,cycleway,footway,path,steps,track,via_ferrata -o $graph_squares.work/graph.osm.pbf --overwrite" \
        "the recorded calls" \
    && expect_absent "$calls" "-o $graph_squares.work/nodes.opl" "the recorded calls" \
    && expect_contains "$output" "Filed 2 trails (4 nodes) in 2 squares" "the summary" \
    && expect_contains "$output" "left out 1 that may not be walked" "the summary" \
    && expect_contains "$output" "left out 1 running out of the extract" "the summary" \
    && expect_contains "$output" "Marked complete" "the summary"; then
    graph_manifest="$(cat "$graph_squares/graph-manifest.json")"
    if [[ "$(ls "$graph_squares/cells")" != $'graph1_z10_547_357.cell\ngraph1_z10_548_357.cell' ]]; then
        fail "the squares are not the ones the trails touch" "$(ls "$graph_squares/cells")"
    elif [[ "$graph_manifest" != *'"kind" : "graph"'* || -e "$graph_squares/manifest.json" ]]; then
        fail "the manifest does not say it is the trail graph's, or was written where the day hikes' goes" \
            "$graph_manifest"
    elif [[ -e "$graph_squares.spool" ]]; then
        fail "the spool was left behind"
    else
        pass
    fi
fi

# What the app reads a region out of, held to Overpass's graph in
# TrailGraphSquareLibraryTests: the ways by id with every node's id and
# position, the six tags an edge keeps and no other, and the first hiking
# route's name.
graph_expected='{"scale":1000000,"ways":[{"highway":"path","id":300,"nodes":[[1,47630000,12860000],[2,47631000,12860000]],"tags":{"hikingRoute":"Alpine Route","name":"Local Path","surface":"gravel"}},{"highway":"footway","id":302,"nodes":[[3,47632000,12870000],[4,47632000,12650000]],"tags":{"access":"private","hikingRoute":"E4"}}]}'
run_script "trail-cells inspect reads back the trails a square was built from" \
    "$trail_cells" inspect "$graph_squares/cells/graph1_z10_548_357.cell" --json
if expect_status 0; then
    if [[ "$output" == "$graph_expected" ]]; then
        pass
    else
        fail "the square does not hold the trails" "$output"
    fi
fi

run_script "trail-cells upload plans the trail graph's squares under their own manifest" \
    "$trail_cells" upload "$graph_squares" --environment development --dry-run --against "$cells_work/routes-remote.json"
if expect_status 0 \
    && expect_contains "$output" \
        "iCloud.tappium.com.OpenHikes, development, graph1_manifest: 2 squares to upload, 0 to delete, 0 unchanged." \
        "the plan"; then
    pass
fi

# Trails across the date line, as OpenStreetMap writes them: way 500 steps east
# from 179.5° to −179.5°, way 501 west from −179.5° to 179.5°, and way 502 runs
# from 178° to 179.9° before it steps across. Read the short way, each is filed
# under every square it crosses, the ones no node of it is in among them, and
# none is at Greenwich.
: > "$cells_work/graph-dateline-relations.opl"
cat > "$cells_work/graph-dateline-ways.opl" <<'GRAPH'
w500 Thighway=path Nn500x179.5y0.01,n501x-179.5y0.01
w501 Thighway=path Nn502x-179.5y-0.01,n503x179.5y-0.01
w502 Thighway=path Nn504x178y-16.8,n505x179.9y-16.8,n506x-179.9y-16.8
GRAPH
graph_dateline_squares="$cells_work/graph-dateline"
STUB_OSMIUM_WAYS="$cells_work/graph-dateline-ways.opl" \
    STUB_OSMIUM_RELATIONS="$cells_work/graph-dateline-relations.opl" \
    run_script "trail-cells build-graph files a trail across the date line under every square it crosses, and none at Greenwich" \
    "$trail_cells" build-graph "$cells_work/extract.osm.pbf" --out "$graph_dateline_squares" --world
graph_dateline_expected="$(printf 'graph1_z10_%s.cell\n' 1022_511 1023_511 0_511 1_511 1022_512 1023_512 0_512 1_512 \
    1018_560 1019_560 1020_560 1021_560 1022_560 1023_560 0_560 | LC_ALL=C sort)"
if expect_status 0 && expect_contains "$output" "Filed 3 trails (7 nodes) in 15 squares" "the summary"; then
    graph_dateline_files="$(ls "$graph_dateline_squares/cells" | LC_ALL=C sort)"
    if [[ "$graph_dateline_files" == *graph1_z10_512_* ]]; then
        fail "a trail across the date line was filed at Greenwich" "$graph_dateline_files"
    elif [[ "$graph_dateline_files" != "$graph_dateline_expected" ]]; then
        fail "the squares are not every one the trails cross" "$graph_dateline_files"
    else
        pass
    fi
fi

# A square the step across the line passes through holds the trail whole, as
# a square holds any trail that crosses one of its regions.
run_script "trail-cells build-graph keeps a trail whole in a square its step across the date line reaches" \
    "$trail_cells" inspect "$graph_dateline_squares/cells/graph1_z10_1023_511.cell" --json
if expect_status 0; then
    if [[ "$output" == '{"scale":1000000,"ways":[{"highway":"path","id":500,"nodes":[[500,10000,179500000],[501,10000,-179500000]],"tags":{}}]}' ]]; then
        pass
    else
        fail "the square does not hold the trail across the line" "$output"
    fi
fi

run_script "trail-cells build-graph keeps a trail whole in a square an ordinary step of it crosses" \
    "$trail_cells" inspect "$graph_dateline_squares/cells/graph1_z10_1020_560.cell" --json
if expect_status 0; then
    if [[ "$output" == '{"scale":1000000,"ways":[{"highway":"path","id":502,"nodes":[[504,-16800000,178000000],[505,-16800000,179900000],[506,-16800000,-179900000]],"tags":{}}]}' ]]; then
        pass
    else
        fail "the square does not hold the trail that crosses it" "$output"
    fi
fi

# The trail maker's archive holds every way the trail graph's build would and
# the roads that join them, but a motorway or a road closed to walkers, in
# z12 tiles of one PMTiles archive named for the hour the extract is current
# to. osmium cuts the ways into bands of longitude and streams each into the
# tool; the stub answers every band with the same ways, as it would a way
# across every band's edge, and each is filed once. Way 307 reaches east into
# the next tile, and is in both.
cat > "$cells_work/routing-ways.opl" <<'ROUTING'
n9 Tbarrier=gate x12.86 y47.63
w300 Thighway=path,name=Local%20%Path,surface=gravel Nn1x12.86y47.63,n2x12.86y47.631
w301 Thighway=track,access=private Nn2x12.86y47.631,n3x12.87y47.632
w303 Thighway=residential Nn5x12.86y47.63,n6x12.861y47.63
w305 Thighway=motorway Nn7x12.86y47.63,n8x12.87y47.63
w306 Thighway=primary,foot=no Nn7x12.86y47.63,n8x12.87y47.63
w307 Thighway=service Nn10x12.80y47.63,n11x12.95y47.63
ROUTING
routing_out="$cells_work/routing"
routing_filters="r/route=hiking w/highway=bridleway,cycleway,footway,living_street,path,pedestrian,primary,primary_link,residential,road,secondary,secondary_link,service,steps,tertiary,tertiary_link,track,unclassified,via_ferrata"
STUB_OSMIUM_WAYS="$cells_work/routing-ways.opl" \
    STUB_OSMIUM_RELATIONS="$cells_work/graph-relations.opl" \
    STUB_OSMIUM_TIMESTAMP="2026-11-22T00:00:00Z" \
    run_script "trail-cells build-routing cuts the ways and roads into bands, streams them in, and files each once" \
    "$trail_cells" build-routing "$cells_work/extract.osm.pbf" --out "$routing_out" --world
if expect_status 0 \
    && expect_contains "$calls" \
        "osmium tags-filter $cells_work/extract.osm.pbf $routing_filters -f pbf,add_metadata=false -o $routing_out.work/routing.osm.pbf --overwrite" \
        "the recorded calls" \
    && expect_contains "$calls" \
        "osmium extract $routing_out.work/routing.osm.pbf --config $routing_out.work/bands.json --directory $routing_out.work/bands --overwrite" \
        "the recorded calls" \
    && expect_contains "$calls" \
        "osmium add-locations-to-ways $routing_out.work/bands/band-8.osm.pbf --ignore-missing-nodes -i sparse_mem_array -f opl,add_metadata=false,locations_on_ways=true -o -" \
        "the recorded calls" \
    && expect_contains "$output" "Filed 3 ways (6 nodes)" "the summary" \
    && expect_contains "$output" "in 3 tiles at zoom 12" "the summary" \
    && expect_contains "$output" "Marked complete" "the summary"; then
    routing_record="$(cat "$routing_out/archive-build.json" 2>/dev/null)"
    if [[ "$(grep -c '^osmium add-locations-to-ways ' <<< "$calls")" != 9 ]]; then
        fail "the ways were not streamed a band at a time" "$calls"
    elif [[ ! -f "$routing_out/routing-20261122-00.pmtiles" ]]; then
        fail "the archive is not named for the hour the extract is current to" "$(ls "$routing_out")"
    elif [[ "$routing_record" != *'"complete" : true'* || "$routing_record" != *'"name" : "routing-20261122-00"'* ]]; then
        fail "the build does not say it is the whole world, or under what name" "$routing_record"
    elif [[ -e "$routing_out.work" || -e "$routing_out.spool" ]]; then
        fail "the work files or the spool were left behind"
    else
        pass
    fi
fi

# What the app reads a region out of, through the archive's own directories as
# the tile server reads them: the trail and both roads, by id, and not the
# private track, the motorway or the road closed to walkers.
routing_expected='{"scale":1000000,"ways":[{"highway":"path","id":300,"nodes":[[1,47630000,12860000],[2,47631000,12860000]],"tags":{"hikingRoute":"Alpine Route","name":"Local Path","surface":"gravel"}},{"highway":"residential","id":303,"nodes":[[5,47630000,12860000],[6,47630000,12861000]],"tags":{}},{"highway":"service","id":307,"nodes":[[10,47630000,12800000],[11,47630000,12950000]],"tags":{}}]}'
run_script "trail-cells archive-tile reads back the ways a tile of the trail graph was built from" \
    "$trail_cells" archive-tile "$routing_out/routing-20261122-00.pmtiles" routing1_z12_2194_1430 --json
if expect_status 0; then
    if [[ "$output" == "$routing_expected" ]]; then
        pass
    else
        fail "the tile does not hold the ways" "$output"
    fi
fi

run_script "trail-cells archive-tile finds no tile of the trail graph where no way is" \
    "$trail_cells" archive-tile "$routing_out/routing-20261122-00.pmtiles" routing1_z12_2196_1430
if expect_status 0 && expect_contains "$output" "no tile 12/2196/1430" "the output"; then
    pass
fi

# 6290 is 2194 with a bit the zoom does not have, which would read that tile.
for routing_tile in routing1_z12_-1_1430 routing1_z12_6290_1430 routing1_z12_2194_4096; do
    run_script "trail-cells archive-tile refuses a tile off the trail graph's grid, $routing_tile" \
        "$trail_cells" archive-tile "$routing_out/routing-20261122-00.pmtiles" "$routing_tile"
    if expect_status 2 && expect_contains "$output" "'$routing_tile' is not the name of a square of any set" "the error"; then
        pass
    fi
done

# A band osmium gave up on ends the tool's input like the last band, and the
# tool writes what it had. The script takes it away again, so upload-archive
# never finds a world build missing a band.
STUB_OSMIUM_WAYS="$cells_work/routing-ways.opl" \
    STUB_OSMIUM_RELATIONS="$cells_work/graph-relations.opl" \
    STUB_OSMIUM_TIMESTAMP="2026-11-22T00:00:00Z" STUB_OSMIUM_FAIL_BAND=band-3 \
    run_script "trail-cells build-routing leaves nothing to upload when a band fails" \
    "$trail_cells" build-routing "$cells_work/extract.osm.pbf" --out "$cells_work/routing-failed" --world
if expect_status 1 && expect_contains "$output" "the trail maker's graph was not built" "the error"; then
    if [[ -e "$cells_work/routing-failed/archive-build.json" \
        || -e "$cells_work/routing-failed/routing-20261122-00.pmtiles" ]]; then
        fail "a build missing a band was left to upload" "$(ls "$cells_work/routing-failed")"
    else
        pass
    fi
fi

# A tool that is killed cannot take away its staging and its spool, gigabytes for
# the planet. The script does, and clears what an earlier run left before the
# tool starts. This one stands in for the tool, names them as it does, and
# prints what it found there.
routing_killed="$cells_work/routing-killed"
mkdir -p "$cells_work/killed-tool" "$routing_killed.work/build.spool"
cat > "$cells_work/killed-tool/trail-cells" <<'TOOL'
#!/bin/bash
[[ "$1" != routing-filters ]] || { echo r/route=hiking; exit; }
cat > /dev/null
while [[ "$1" != --out ]]; do shift; done
ls -d "$2"* 2>/dev/null
mkdir -p "$2.spool" "$2.staging-1"
touch "$2.spool/548_357.spool" "$2.staging-1/routing-20261122-00.pmtiles"
kill -9 $$
TOOL
chmod +x "$cells_work/killed-tool/trail-cells"
OPENHIKES_TRAIL_CELLS_BUILD="$cells_work/killed-tool" \
    run_script "trail-cells build-routing leaves nothing of a tool that was killed, nor of an earlier one" \
    "$trail_cells" build-routing "$cells_work/extract.osm.pbf" --out "$routing_killed" --world
if expect_status 1 \
    && expect_contains "$output" "the trail maker's graph was not built" "the error" \
    && expect_absent "$output" "$routing_killed.work/build" "what the tool found"; then
    if [[ -e "$routing_killed" ]] || compgen -G "$routing_killed.work/build*" > /dev/null; then
        fail "the tool's files were left behind" "$(ls -R "$routing_killed"*)"
    else
        pass
    fi
fi

# A failed build leaves an earlier one where it was, and a whole one replaces
# it, archive and record together.
routing_earlier="$cells_work/routing-earlier"
mkdir -p "$routing_earlier"
cp "$routing_out/archive-build.json" "$routing_earlier/archive-build.json"
cp "$routing_out/routing-20261122-00.pmtiles" "$routing_earlier/routing-20261115-00.pmtiles"
STUB_OSMIUM_WAYS="$cells_work/routing-ways.opl" \
    STUB_OSMIUM_RELATIONS="$cells_work/graph-relations.opl" \
    STUB_OSMIUM_TIMESTAMP="2026-11-22T00:00:00Z" STUB_OSMIUM_FAIL_BAND=band-3 \
    run_script "trail-cells build-routing keeps an earlier build when a band fails" \
    "$trail_cells" build-routing "$cells_work/extract.osm.pbf" --out "$routing_earlier" --world
if expect_status 1 && expect_contains "$output" "the trail maker's graph was not built" "the error"; then
    if ! cmp -s "$routing_earlier/routing-20261115-00.pmtiles" "$routing_out/routing-20261122-00.pmtiles" \
        || ! cmp -s "$routing_earlier/archive-build.json" "$routing_out/archive-build.json"; then
        fail "the earlier build was not kept as it was" "$(ls "$routing_earlier")"
    elif [[ -e "$routing_earlier/routing-20261122-00.pmtiles" ]]; then
        fail "the build missing a band was left beside it" "$(ls "$routing_earlier")"
    else
        pass
    fi
fi

STUB_OSMIUM_WAYS="$cells_work/routing-ways.opl" \
    STUB_OSMIUM_RELATIONS="$cells_work/graph-relations.opl" \
    STUB_OSMIUM_TIMESTAMP="2026-11-22T00:00:00Z" \
    run_script "trail-cells build-routing replaces an earlier build once the new one is whole" \
    "$trail_cells" build-routing "$cells_work/extract.osm.pbf" --out "$routing_earlier" --world
if expect_status 0; then
    if [[ -e "$routing_earlier/routing-20261115-00.pmtiles" ]]; then
        fail "the earlier archive was left beside the new one" "$(ls "$routing_earlier")"
    elif ! cmp -s "$routing_earlier/routing-20261122-00.pmtiles" "$routing_out/routing-20261122-00.pmtiles"; then
        fail "the new archive is not the build's" "$(ls "$routing_earlier")"
    elif [[ "$(cat "$routing_earlier/archive-build.json")" != *'"name" : "routing-20261122-00"'* ]]; then
        fail "the record is not the new build's" "$(cat "$routing_earlier/archive-build.json")"
    else
        pass
    fi
fi

# A directory that holds files and no record is not a build to replace, and
# is refused before osmium is asked anything, with its files as they were.
routing_foreign="$cells_work/routing-foreign"
mkdir -p "$routing_foreign"
printf 'not ours' > "$routing_foreign/routing-20261122-00.pmtiles"
STUB_OSMIUM_WAYS="$cells_work/routing-ways.opl" \
    STUB_OSMIUM_RELATIONS="$cells_work/graph-relations.opl" \
    STUB_OSMIUM_TIMESTAMP="2026-11-22T00:00:00Z" \
    run_script "trail-cells build-routing refuses a directory that is not an earlier build, and leaves it as it was" \
    "$trail_cells" build-routing "$cells_work/extract.osm.pbf" --out "$routing_foreign" --world
if expect_status 1 \
    && expect_contains "$output" "is not an earlier archive to replace" "the error" \
    && expect_absent "$calls" "osmium" "the recorded calls"; then
    if [[ "$(cat "$routing_foreign/routing-20261122-00.pmtiles" 2>/dev/null)" == "not ours" ]]; then
        pass
    else
        fail "the file in the directory was changed" "$(ls "$routing_foreign")"
    fi
fi

STUB_OSMIUM_WAYS="$cells_work/routing-ways.opl" \
    STUB_OSMIUM_RELATIONS="$cells_work/graph-relations.opl" \
    STUB_OSMIUM_TIMESTAMP="2026-11-22T00:00:00Z" \
    run_script "trail-cells build-routing says a region is not the world" \
    "$trail_cells" build-routing "$cells_work/extract.osm.pbf" --out "$cells_work/routing-region"
if expect_status 0 && expect_contains "$output" "Not marked complete" "the summary"; then
    pass
fi

# The app reads a tile the archive does not hold as ground with no ways on it,
# so a regional build would blank every road outside its region.
run_script "trail-cells upload-archive refuses a routing build that is not the whole world, before sending anything" \
    "$trail_cells" upload-archive "$cells_work/routing-region"
if expect_status 1 \
    && expect_contains "$output" "routing-20261122-00 is not the whole world" "the error" \
    && expect_absent "$calls" "curl" "the requests"; then
    pass
fi

# The digest is what an upload compares, so the same extract has to give the
# same squares, or every refresh would send the whole world again.
run_script "trail-cells build files the same extract into the same squares, and says a region is not the world" \
    "$trail_cells" build "$cells_work/extract.osm.pbf" --out "$cells_work/region"
if expect_status 0 \
    && expect_contains "$output" "Not marked complete" "the summary" \
    && expect_contains "$(cat "$cells_work/region/manifest.json")" '"complete" : false' "the manifest"; then
    if diff <(grep '"digest"' "$cells_squares/manifest.json") <(grep '"digest"' "$cells_work/region/manifest.json") \
        >/dev/null \
        && cmp -s "$cells_squares/cells/trails1_550_771.cell" "$cells_work/region/cells/trails1_550_771.cell"; then
        pass
    else
        fail "a second build of the same extract wrote different squares"
    fi
fi

mkdir -p "$cells_work/not-a-build"
echo "somebody's notes" > "$cells_work/not-a-build/notes.txt"
run_script "trail-cells build refuses a directory that holds something else before osmium runs, and leaves it alone" \
    "$trail_cells" build "$cells_work/extract.osm.pbf" --out "$cells_work/not-a-build"
if expect_status 1 && expect_contains "$output" "not an earlier build" "the error" \
    && expect_absent "$calls" "osmium" "the recorded calls"; then
    if [[ "$(ls "$cells_work/not-a-build")" == "notes.txt" ]]; then
        pass
    else
        fail "the directory was written into" "$(ls "$cells_work/not-a-build")"
    fi
fi

run_script "trail-cells' tool refuses that directory too" \
    "$OPENHIKES_TRAIL_CELLS_BUILD/trail-cells" build --relations "$cells_work/relations.opl" \
    --ways "$cells_work/ways.opl" --out "$cells_work/not-a-build"
if expect_status 1 && expect_contains "$output" "not an earlier build" "the error"; then
    if [[ "$(ls "$cells_work/not-a-build")" == "notes.txt" ]]; then
        pass
    else
        fail "the directory was written into" "$(ls "$cells_work/not-a-build")"
    fi
fi

# A build that fails as it writes leaves the earlier one in --out whole, with
# nothing beside it, and the next build replaces that one. Each of the four
# kinds, over a copy of its build above. The limit no square is under is what
# fails the write.
for replace_case in \
    "build:$cells_squares:manifest.json:relations.opl:ways.opl" \
    "build-routes:$routes_squares:routes-manifest.json:routes-relations.opl:ways.opl" \
    "build-places:$places_squares:places-manifest.json:place-relations.opl:place-ways.opl" \
    "build-graph:$graph_squares:graph-manifest.json:graph-relations.opl:graph-ways.opl"; do
    IFS=: read -r replace_command replace_from replace_manifest replace_relations replace_ways <<< "$replace_case"
    replace_parent="$cells_work/replace-$replace_command"
    replace_out="$replace_parent/squares"
    mkdir -p "$replace_parent"
    cp -R "$replace_from" "$replace_out"
    # A square the next build does not write, and a manifest it would not
    # write alike, even in the same second.
    printf 'old' > "$replace_out/cells/old.cell"
    printf '\n' >> "$replace_out/$replace_manifest"
    cp -R "$replace_out" "$replace_parent/before"

    OPENHIKES_TRAIL_CELLS_MAXIMUM_BYTES=1 \
        STUB_OSMIUM_NODES="$cells_work/place-nodes.opl" \
        STUB_OSMIUM_RELATIONS="$cells_work/$replace_relations" \
        STUB_OSMIUM_WAYS="$cells_work/$replace_ways" \
        run_script "trail-cells $replace_command keeps the earlier build when one fails as it writes" \
        "$trail_cells" "$replace_command" "$cells_work/extract.osm.pbf" --out "$replace_out" --world
    if expect_status 1 && expect_contains "$output" "past what one asset upload takes" "the error"; then
        if ! diff -r "$replace_parent/before" "$replace_out" >/dev/null; then
            fail "the earlier build was not kept as it was" "$(ls -R "$replace_out")"
        elif [[ "$(ls "$replace_parent")" != $'before\nsquares\nsquares.work' ]]; then
            fail "the failed build left more than its working files" "$(ls "$replace_parent")"
        else
            pass
        fi
    fi

    STUB_OSMIUM_NODES="$cells_work/place-nodes.opl" \
        STUB_OSMIUM_RELATIONS="$cells_work/$replace_relations" \
        STUB_OSMIUM_WAYS="$cells_work/$replace_ways" \
        run_script "trail-cells $replace_command replaces the earlier build once the new one is whole" \
        "$trail_cells" "$replace_command" "$cells_work/extract.osm.pbf" --out "$replace_out" --world
    if expect_status 0; then
        if ! diff -r "$replace_from/cells" "$replace_out/cells" >/dev/null; then
            fail "the squares are not the new build's" "$(ls "$replace_out/cells")"
        elif [[ "$(ls "$replace_out")" != "cells"$'\n'"$replace_manifest" ]]; then
            fail "the output is not one build" "$(ls "$replace_out")"
        elif cmp -s "$replace_parent/before/$replace_manifest" "$replace_out/$replace_manifest"; then
            fail "the manifest is the earlier build's"
        elif [[ "$(ls "$replace_parent")" != $'before\nsquares' ]]; then
            fail "the build left something beside it" "$(ls "$replace_parent")"
        else
            pass
        fi
    fi
done

# Squares that cannot be moved, which is found out only once the manifest has
# been: it goes back beside them.
replace_locked="$cells_work/replace-locked"
mkdir -p "$replace_locked"
cp -R "$cells_squares" "$replace_locked/squares"
printf '\n' >> "$replace_locked/squares/manifest.json"
cp -R "$replace_locked/squares" "$replace_locked/before"
chmod 555 "$replace_locked/squares/cells"
run_script "trail-cells build puts the earlier build back when it cannot be replaced" \
    "$trail_cells" build "$cells_work/extract.osm.pbf" --out "$replace_locked/squares" --world
chmod 755 "$replace_locked/squares/cells"
if expect_status 1; then
    if ! diff -r "$replace_locked/before" "$replace_locked/squares" >/dev/null; then
        fail "the earlier build was not put back" "$(ls -R "$replace_locked/squares")"
    elif [[ "$(ls "$replace_locked")" != $'before\nsquares\nsquares.work' ]]; then
        fail "the failed build left more than its working files" "$(ls "$replace_locked")"
    else
        pass
    fi
fi

# What osmium writes when it is not asked for positions. Filing it would be a
# build with no routes in it that reports nothing wrong.
STUB_OSMIUM_NO_POSITIONS=1 run_script "trail-cells build refuses ways that carry no positions" \
    "$trail_cells" build "$cells_work/extract.osm.pbf" --out "$cells_work/no-positions"
if expect_status 1 && expect_contains "$output" "carries its nodes' positions" "the error"; then
    if [[ -e "$cells_work/no-positions/manifest.json" ]]; then
        fail "a build with no routes was written anyway"
    else
        pass
    fi
fi

mv "$stub_bin/osmium" "$stub_bin/osmium.away"
run_script "trail-cells build says how to get osmium when it is not installed" \
    "$trail_cells" build "$cells_work/extract.osm.pbf" --out "$cells_work/no-osmium"
mv "$stub_bin/osmium.away" "$stub_bin/osmium"
if expect_status 1 && expect_contains "$output" "brew install osmium-tool" "the error"; then
    pass
fi

for build_command in build build-routes build-places build-graph; do
    run_script "trail-cells $build_command needs an extract" \
        "$trail_cells" "$build_command" --out "$cells_work/none"
    if expect_status 2 \
        && expect_contains "$output" "$build_command needs an OpenStreetMap extract" "the error" \
        && expect_absent "$calls" "osmium" "the recorded calls"; then
        pass
    fi
done

run_script "trail-cells build says when the extract is not there" \
    "$trail_cells" build "$cells_work/missing.osm.pbf"
if expect_status 1 && expect_contains "$output" "there is no file" "the error" \
    && expect_absent "$calls" "osmium" "the recorded calls"; then
    pass
fi

run_script "trail-cells build rejects an option it does not understand" \
    "$trail_cells" build "$cells_work/extract.osm.pbf" --planet
if expect_status 2 && expect_contains "$output" "unknown option '--planet'" "the error" \
    && expect_absent "$calls" "osmium" "the recorded calls"; then
    pass
fi

# Each of the three sets the app reads from the tile server is packed out of
# its build into one PMTiles archive, a square a tile, named for the set and
# the hour the extract is current to. Every square reads back out of it,
# through the archive's own directories as the tile server reads them, as the
# very file the build wrote: archive-tile prints it as inspect prints the file.
for pack_case in "trails:$cells_squares:11 to 11" "routes:$routes_squares:7 to 11" "places:$places_squares:9 to 9"; do
    IFS=: read -r pack_list pack_build pack_zooms <<< "$pack_case"
    pack_archive="$pack_build.archive/$pack_list-20261112-21.pmtiles"
    run_script "trail-cells pack packs the $pack_list squares into one archive named for the set and the hour" \
        "$trail_cells" pack "$pack_build"
    if expect_status 0 \
        && expect_contains "$output" "Packed $(ls "$pack_build/cells" | wc -l | tr -d ' ') squares of the $pack_list" \
            "the summary" \
        && expect_contains "$output" "at zoom $pack_zooms." "the summary" \
        && expect_contains "$output" "Every tile read back as its square's file." "the summary" \
        && expect_contains "$output" "Next, Scripts/trail-cells.sh upload-archive $pack_build.archive" "the output"; then
        pack_record="$(cat "$pack_build.archive/archive-build.json" 2>/dev/null)"
        if [[ ! -f "$pack_archive" ]]; then
            fail "the archive is not named for the set and the hour" "$(ls "$pack_build.archive")"
        elif [[ "$pack_record" != *'"complete" : true'* || "$pack_record" != *"\"list\" : \"$pack_list\""* \
            || "$pack_record" != *"\"name\" : \"$pack_list-20261112-21\""* \
            || "$pack_record" != *"\"zoom\" : ${pack_zooms##* }"* ]]; then
            fail "the pack does not say what it is" "$pack_record"
        elif compgen -G "$pack_build.archive.staging*" > /dev/null; then
            fail "the staging directory was left behind"
        else
            pass
        fi
    fi

    pack_unread=""
    for pack_file in "$pack_build"/cells/*.cell; do
        pack_square="$(basename "$pack_file" .cell)"
        run_script "trail-cells archive-tile reads $pack_square back" \
            "$trail_cells" archive-tile "$pack_archive" "$pack_square" --json
        pack_tile="$output"
        run_script "trail-cells inspect reads $pack_square" "$trail_cells" inspect "$pack_file" --json
        [[ "$pack_tile" == "$output" && -n "$output" ]] || pack_unread+="$pack_square "
    done
    current="trail-cells archive-tile reads every $pack_list square back as the file the build wrote"
    if [[ -z "$pack_unread" ]]; then
        pass
    else
        fail "these squares do not read back as their files" "$pack_unread"
    fi
done

run_script "trail-cells archive-tile finds no tile where no square is" \
    "$trail_cells" archive-tile "$cells_squares.archive/trails-20261112-21.pmtiles" trails1_0_0
if expect_status 0 && expect_contains "$output" "no tile 11/0/0" "the output"; then
    pass
fi

run_script "trail-cells archive-tile refuses a square of a set at a zoom the archive does not hold" \
    "$trail_cells" archive-tile "$cells_squares.archive/trails-20261112-21.pmtiles" places1_100_200
if expect_status 2 \
    && expect_contains "$output" "places1_100_200 is a places square, at zoom 9, and the archive holds zoom 11 to 11" \
        "the error"; then
    pass
fi

run_script "trail-cells archive-tile refuses a name that is no square" \
    "$trail_cells" archive-tile "$cells_squares.archive/trails-20261112-21.pmtiles" trails1_720_0
if expect_status 2 && expect_contains "$output" "'trails1_720_0' is not the name of a square of any set" "the error"; then
    pass
fi

# The app reads a square the archive does not hold as ground with nothing on
# it, so a region packed would answer "nothing here" for the rest of the world.
run_script "trail-cells pack refuses a build that is not the whole world, and writes nothing" \
    "$trail_cells" pack "$cells_work/region"
if expect_status 1 && expect_contains "$output" "region is not the whole world" "the error"; then
    if [[ -e "$cells_work/region.archive" ]] || compgen -G "$cells_work/region.archive.staging*" > /dev/null; then
        fail "something was written for a build that is not the world" "$(ls "$cells_work")"
    else
        pass
    fi
fi

run_script "trail-cells pack refuses the trail graph's squares, which the app reads from the trail maker's archive" \
    "$trail_cells" pack "$graph_squares"
if expect_status 1 && expect_contains "$output" "the trail maker's archive, which build-routing builds" "the error" \
    && [[ ! -e "$graph_squares.archive" ]]; then
    pass
fi

run_script "trail-cells pack refuses a name that is not its set's" \
    "$trail_cells" pack "$cells_squares" --out "$cells_work/misnamed" --name routes-20261112-21
if expect_status 1 \
    && expect_contains "$output" "'routes-20261112-21' is not a name the app asks the tile server for: \`trails\`" \
        "the error" \
    && [[ ! -e "$cells_work/misnamed" ]]; then
    pass
fi

# The layer's build with its kind taken off reads as the day hikes', and lists
# squares the day hikes' archive has no tile for.
mkdir -p "$cells_work/stray-squares"
sed 's/"kind" : "routes",//' "$routes_squares/routes-manifest.json" > "$cells_work/stray-squares/manifest.json"
run_script "trail-cells pack refuses a build that lists another set's square" \
    "$trail_cells" pack "$cells_work/stray-squares"
if expect_status 1 && expect_contains "$output" "which is not one of the trails squares" "the error"; then
    pass
fi

run_script "trail-cells pack refuses a directory that holds something else, and leaves it alone" \
    "$trail_cells" pack "$cells_squares" --out "$cells_work/not-a-build"
if expect_status 1 && expect_contains "$output" "is not an earlier pack to replace" "the error"; then
    if [[ "$(ls "$cells_work/not-a-build")" != "notes.txt" ]]; then
        fail "the directory was written into" "$(ls "$cells_work/not-a-build")"
    elif compgen -G "$cells_work/not-a-build.staging*" > /dev/null; then
        fail "the staging directory was left behind"
    else
        pass
    fi
fi

# The staging directory is made beside the output under a name of its own, so
# a build that happens to sit where a name taken from the output would put it
# is packed, not deleted.
cp -R "$cells_squares" "$cells_work/beside.staging"
run_script "trail-cells pack leaves alone a build named as the output's staging directory would be" \
    "$trail_cells" pack "$cells_work/beside.staging" --out "$cells_work/beside"
if expect_status 0; then
    if [[ ! -f "$cells_work/beside.staging/manifest.json" ]] \
        || [[ "$(ls "$cells_work/beside.staging/cells" | wc -l)" != "$(ls "$cells_squares/cells" | wc -l)" ]]; then
        fail "the build was deleted" "$(ls -R "$cells_work/beside.staging" 2>&1 | head -5)"
    elif [[ ! -f "$cells_work/beside/trails-20261112-21.pmtiles" ]]; then
        fail "nothing was packed" "$(ls "$cells_work/beside")"
    elif compgen -G "$cells_work/beside.staging-*" > /dev/null; then
        fail "the staging directory was left behind"
    else
        pass
    fi
fi

# A pack replaces an earlier one, archive and record together, and the record
# names the archive that is there.
run_script "trail-cells pack names an archive as it is told" \
    "$trail_cells" pack "$cells_squares" --out "$cells_work/repacked" --name trails-20261105-00
if expect_status 0 && [[ -f "$cells_work/repacked/trails-20261105-00.pmtiles" ]]; then
    pass
fi
run_script "trail-cells pack replaces an earlier pack once the new one reads back" \
    "$trail_cells" pack "$cells_squares" --out "$cells_work/repacked"
if expect_status 0; then
    if [[ "$(ls "$cells_work/repacked" | tr '\n' ' ')" != "archive-build.json trails-20261112-21.pmtiles " ]]; then
        fail "the earlier archive was left beside the new one" "$(ls "$cells_work/repacked")"
    elif ! cmp -s "$cells_work/repacked/trails-20261112-21.pmtiles" "$cells_squares.archive/trails-20261112-21.pmtiles"; then
        fail "a second pack of the same build is not the same archive"
    elif [[ "$(cat "$cells_work/repacked/archive-build.json")" != *'"name" : "trails-20261112-21"'* ]]; then
        fail "the record is not the new pack's" "$(cat "$cells_work/repacked/archive-build.json")"
    else
        pass
    fi
fi

# A pack stopped part of the way, here by an archive that cannot be deleted,
# leaves no record: upload-archive goes by the record, so one left behind
# would name an archive that is gone or half replaced.
cp -R "$cells_squares.archive" "$cells_work/stopped"
mkdir "$cells_work/stopped/a-stuck.pmtiles"
: > "$cells_work/stopped/a-stuck.pmtiles/file"
chmod 555 "$cells_work/stopped/a-stuck.pmtiles"
run_script "trail-cells pack leaves no record when it is stopped while replacing an earlier pack" \
    "$trail_cells" pack "$cells_squares" --out "$cells_work/stopped"
chmod 755 "$cells_work/stopped/a-stuck.pmtiles"
if expect_status 1; then
    if [[ ! -e "$cells_work/stopped/a-stuck.pmtiles/file" ]]; then
        fail "the pack was not stopped where it was meant to be" "$(ls "$cells_work/stopped")"
    elif [[ -e "$cells_work/stopped/archive-build.json" ]]; then
        fail "a record was left for upload-archive to go by" "$(ls "$cells_work/stopped")"
    else
        pass
    fi
fi

# Nor does it go on past a record it cannot delete, which would then vouch for
# an archive it is not of.
cp -R "$cells_squares.archive" "$cells_work/locked"
mv "$cells_work/locked/trails-20261112-21.pmtiles" "$cells_work/locked/trails-20261105-00.pmtiles"
chflags uchg "$cells_work/locked/archive-build.json"
run_script "trail-cells pack leaves an earlier pack as it was when its record cannot be deleted" \
    "$trail_cells" pack "$cells_squares" --out "$cells_work/locked"
chflags nouchg "$cells_work/locked/archive-build.json"
if expect_status 1; then
    if [[ "$(ls "$cells_work/locked" | tr '\n' ' ')" == "archive-build.json trails-20261105-00.pmtiles " ]]; then
        pass
    else
        fail "the earlier archive was replaced under its record" "$(ls "$cells_work/locked")"
    fi
fi

# The planet is kept current from OpenStreetMap's published changes, because
# the volunteers who serve it asked that it not be downloaded again for each
# refresh. A pass that says more are waiting is followed by another, and any
# other answer ends the command.
cells_planet="$cells_work/planet.osm.pbf"
printf 'planet' > "$cells_planet"
STUB_PYOSMIUM_STATUSES="1 1 0" \
    run_script "trail-cells update-planet applies the changes again while more are waiting, then says how current the planet is" \
    "$trail_cells" update-planet "$cells_planet"
if expect_status 0 \
    && expect_contains "$calls" "pyosmium-up-to-date -v --size 4096 $cells_planet" "the recorded calls" \
    && expect_contains "$output" "$cells_planet is current to 2026-11-12T21:23:05Z." "the output"; then
    if [[ "$(grep -c '^pyosmium-up-to-date ' <<< "$calls")" != 3 ]]; then
        fail "the changes were not applied in three passes" "$calls"
    else
        pass
    fi
fi

STUB_PYOSMIUM_STATUSES="1 3" \
    run_script "trail-cells update-planet stops at a pass that fails, and hands on the size it was given" \
    "$trail_cells" update-planet "$cells_planet" --size 1024
if expect_status 1 \
    && expect_contains "$calls" "pyosmium-up-to-date -v --size 1024 $cells_planet" "the recorded calls" \
    && expect_contains "$output" "stopped with status 3" "the error"; then
    if [[ "$(grep -c '^pyosmium-up-to-date ' <<< "$calls")" != 2 ]]; then
        fail "a pass ran after the one that failed" "$calls"
    else
        pass
    fi
fi

# A pass that fills the disk has downloaded its changes for nothing, so the
# room for the new copy is checked before the first one is asked for.
cat > "$stub_bin/df" <<'STUB'
#!/usr/bin/env bash
printf 'Filesystem 1024-blocks Used Available Capacity Mounted on\n'
printf '/dev/disk3s5 1000 999 1 100%% /\n'
STUB
chmod +x "$stub_bin/df"
run_script "trail-cells update-planet asks for no changes while there is no room beside the planet for its new copy" \
    "$trail_cells" update-planet "$cells_planet"
rm "$stub_bin/df"
if expect_status 1 && expect_contains "$output" "there is no room beside $cells_planet" "the error" \
    && expect_absent "$calls" "pyosmium-up-to-date" "the recorded calls"; then
    pass
fi

mv "$stub_bin/pyosmium-up-to-date" "$stub_bin/pyosmium-up-to-date.away"
run_script "trail-cells update-planet says how to get pyosmium when it is not installed" \
    "$trail_cells" update-planet "$cells_planet"
mv "$stub_bin/pyosmium-up-to-date.away" "$stub_bin/pyosmium-up-to-date"
if expect_status 1 && expect_contains "$output" "pipx install osmium" "the error"; then
    pass
fi

run_script "trail-cells update-planet says where a first planet comes from when there is none" \
    "$trail_cells" update-planet "$cells_work/missing-planet.osm.pbf"
if expect_status 1 && expect_contains "$output" "there is no file" "the error" \
    && expect_contains "$output" "wiki.openstreetmap.org/wiki/Planet.osm" "the error" \
    && expect_absent "$calls" "pyosmium-up-to-date" "the recorded calls"; then
    pass
fi

run_script "trail-cells update-planet takes its size in whole megabytes" \
    "$trail_cells" update-planet "$cells_planet" --size 1GB
if expect_status 2 && expect_contains "$output" "whole number of megabytes" "the error" \
    && expect_absent "$calls" "pyosmium-up-to-date" "the recorded calls"; then
    pass
fi

# An upload is planned against what the database holds. Here that is read from
# a file, because nothing in this suite may reach CloudKit: one square as the
# build has it, and one the build no longer has.
cells_digest="$(grep -B 1 '"name" : "trails1_550_771"' "$cells_squares/manifest.json" \
    | sed -n 's/.*"digest" : "\(.*\)".*/\1/p')"
cat > "$cells_work/remote.json" <<EOF
{
  "manifestExists": true,
  "complete": true,
  "listed": ["trails1_550_771", "trails1_10_10"],
  "digests": { "trails1_550_771": "$cells_digest", "trails1_10_10": "0000" }
}
EOF

run_script "trail-cells upload plans to send what changed, delete what is gone and skip the rest" \
    "$trail_cells" upload "$cells_squares" --environment development --dry-run --against "$cells_work/remote.json"
if expect_status 0 \
    && expect_contains "$output" \
        "iCloud.tappium.com.OpenHikes, development, trails1_manifest: 1 squares to upload, 1 to delete, 1 unchanged." \
        "the plan" \
    && expect_absent "$output" "no longer the whole world" "the plan of a world refreshed with a world" \
    && expect_contains "$output" "nothing was changed" "the output"; then
    pass
fi

# A tool from before there were two sets would take the layer's build for the
# day hikes' and list the layer's squares under the day hikes' manifest. The
# next upload of the day hikes leaves those records alone rather than delete
# a square of the layer's for every one it does not have.
cat > "$cells_work/remote-mixed.json" <<EOF
{
  "manifestExists": true,
  "complete": true,
  "listed": ["trails1_550_771", "routes1_z14_550_771", "routes1_z7_34_48"],
  "digests": { "trails1_550_771": "$cells_digest", "routes1_z14_550_771": "0000", "routes1_z7_34_48": "0000" }
}
EOF
run_script "trail-cells upload leaves alone the other set's squares that a manifest lists" \
    "$trail_cells" upload "$cells_squares" --environment development --dry-run --against "$cells_work/remote-mixed.json"
if expect_status 0 \
    && expect_contains "$output" "Leaving alone 2 records trails1_manifest lists that are not its squares." "the plan" \
    && expect_contains "$output" ", trails1_manifest: 1 squares to upload, 0 to delete, 1 unchanged." "the plan"; then
    pass
fi

# A build whose manifest names the other set's squares is not uploaded under
# this one's: here the layer's build, with its kind taken off.
mkdir -p "$cells_work/routes-as-trails"
sed 's/"kind" : "routes",//' "$routes_squares/routes-manifest.json" > "$cells_work/routes-as-trails/manifest.json"
run_script "trail-cells upload refuses a build that lists another set's squares" \
    "$trail_cells" upload "$cells_work/routes-as-trails" --environment development --dry-run \
    --against "$cells_work/remote.json"
if expect_status 1 && expect_contains "$output" "which is not one of the squares under trails1_manifest" "the error"; then
    pass
fi

# A region refreshed against a database that holds the world would delete
# everywhere else, and send every search back to Overpass.
run_script "trail-cells upload refuses to put a region where the whole world is" \
    "$trail_cells" upload "$cells_work/region" --environment production --dry-run --against "$cells_work/remote.json"
if expect_status 1 && expect_contains "$output" "--replace-world" "the error" \
    && expect_contains "$output" "send every search back to Overpass" "the error"; then
    pass
fi

run_script "trail-cells upload replaces the world with a region when it is told that is meant" \
    "$trail_cells" upload "$cells_work/region" --environment production --dry-run --replace-world \
    --against "$cells_work/remote.json"
if expect_status 0 && expect_contains "$output" ", production, trails1_manifest: 1 squares to upload, 1 to delete" "the plan" \
    && expect_contains "$output" "Before any square is touched" "the plan"; then
    pass
fi

# The flag has to go before the first delete does, or a phone that searches
# meanwhile keeps the gap for thirty days as a place with no trails. The
# database already holds both of the region's squares, so the manifest's list
# gains no name, and it has to be written first all the same.
cells_far_digest="$(grep -B 1 '"name" : "trails1_544_776"' "$cells_work/region/manifest.json" \
    | sed -n 's/.*"digest" : "\(.*\)".*/\1/p')"
cat > "$cells_work/remote-world.json" <<EOF
{
  "manifestExists": true,
  "complete": true,
  "listed": ["trails1_544_776", "trails1_550_771", "trails1_10_10"],
  "digests": { "trails1_544_776": "$cells_far_digest", "trails1_550_771": "$cells_digest", "trails1_10_10": "0000" }
}
EOF
run_script "trail-cells upload stops calling the squares the whole world before it deletes one, with no name to list" \
    "$trail_cells" upload "$cells_work/region" --environment production --dry-run --replace-world \
    --against "$cells_work/remote-world.json"
if expect_status 0 && expect_contains "$output" ", production, trails1_manifest: 0 squares to upload, 1 to delete, 2 unchanged." \
    "the plan" \
    && expect_contains "$output" "Before any square is touched" "the plan"; then
    pass
fi

run_script "trail-cells upload needs to be told which environment" \
    "$trail_cells" upload "$cells_squares" --dry-run --against "$cells_work/remote.json"
if expect_status 2 && expect_contains "$output" "--environment is required" "the error"; then
    pass
fi

run_script "trail-cells upload takes development or production and nothing else" \
    "$trail_cells" upload "$cells_squares" --environment staging --dry-run --against "$cells_work/remote.json"
if expect_status 2 && expect_contains "$output" "development or production" "the error"; then
    pass
fi

run_script "trail-cells upload only plans against a saved state" \
    "$trail_cells" upload "$cells_squares" --environment development --against "$cells_work/remote.json"
if expect_status 2 && expect_contains "$output" "--against only plans" "the error"; then
    pass
fi

run_script "trail-cells upload says where the key comes from when it has none" \
    env -u OPENHIKES_CLOUDKIT_KEY_ID -u OPENHIKES_CLOUDKIT_KEY_FILE \
    "$trail_cells" upload "$cells_squares" --environment development --dry-run
if expect_status 2 && expect_contains "$output" "OPENHIKES_CLOUDKIT_KEY_ID" "the error"; then
    pass
fi

# Each environment has keys of its own in the Console, so each may be named
# apart. With only development's set, an upload to production has no key, and
# says which name it looked for.
run_script "trail-cells upload reads an environment's own key, and not another environment's" \
    env -u OPENHIKES_CLOUDKIT_KEY_ID -u OPENHIKES_CLOUDKIT_KEY_FILE \
    OPENHIKES_CLOUDKIT_KEY_ID_DEVELOPMENT=dev-key OPENHIKES_CLOUDKIT_KEY_FILE_DEVELOPMENT="$cells_work/none.pem" \
    "$trail_cells" upload "$cells_squares" --environment production --dry-run
if expect_status 2 && expect_contains "$output" "OPENHIKES_CLOUDKIT_KEY_ID_PRODUCTION" "the error"; then
    pass
fi

run_script "trail-cells upload does not take a container: it is the app's" \
    "$trail_cells" upload "$cells_squares" --environment development --container iCloud.example --dry-run
if expect_status 2 && expect_contains "$output" "the container is the app's own" "the error"; then
    pass
fi

# prune takes a set out of the public database once no installed build reads
# it there, in an order a stopped prune can carry on from: the manifest says
# the squares are not the whole world before any square goes, so those builds
# ask Overpass instead, and the manifest, the only list of the squares, goes
# last. Planned here against saved states, as upload's are. The manifest lists
# a square that has no record, which there is nothing to delete of, and one of
# the layer's, which is left alone.
cat > "$cells_work/prune-remote.json" <<'EOF'
{
  "manifestExists": true,
  "complete": true,
  "listed": ["trails1_550_771", "trails1_10_10", "trails1_11_11", "routes1_z7_34_48"],
  "digests": { "trails1_550_771": "aaaa", "trails1_10_10": "0000", "routes1_z7_34_48": "0000" }
}
EOF
run_script "trail-cells prune marks the manifest, then deletes the squares it lists, then the manifest" \
    "$trail_cells" prune trails --environment production --dry-run --against "$cells_work/prune-remote.json"
if expect_status 0 \
    && expect_contains "$output" \
        "iCloud.tappium.com.OpenHikes, production, trails1_manifest: 2 squares to delete, then the manifest." "the plan" \
    && expect_contains "$output" "Leaving alone 1 records trails1_manifest lists that are not its squares." "the plan" \
    && expect_contains "$output" "Before any square is deleted, the manifest is made to say the squares are no longer \
the whole world, so the builds that read them send every search back to Overpass." "the plan" \
    && expect_contains "$output" "Dry run: nothing was changed." "the output"; then
    pass
fi

# A prune that stopped after the first step finds the manifest saying so, and
# goes on with the squares still there.
sed 's/"complete": true/"complete": false/' "$cells_work/prune-remote.json" > "$cells_work/prune-resumed.json"
run_script "trail-cells prune carries on from a manifest that already says the squares are not the world" \
    "$trail_cells" prune trails --environment development --dry-run --against "$cells_work/prune-resumed.json"
if expect_status 0 \
    && expect_contains "$output" "The manifest already says the squares are not the whole world." "the plan" \
    && expect_absent "$output" "Before any square is deleted" "the plan"; then
    pass
fi

printf '%s\n' '{ "manifestExists": false, "complete": false, "listed": [], "digests": {} }' \
    > "$cells_work/prune-gone.json"
run_script "trail-cells prune finds nothing to delete where there is no manifest" \
    "$trail_cells" prune places --environment development --dry-run --against "$cells_work/prune-gone.json"
if expect_status 0 \
    && expect_contains "$output" "places1_manifest: there is no manifest, so no list of squares to delete" "the output"; then
    pass
fi

cat > "$cells_work/prune-routes.json" <<'EOF'
{
  "manifestExists": true,
  "complete": true,
  "listed": ["routes1_z7_34_48", "routes1_z14_550_771"],
  "digests": { "routes1_z7_34_48": "0000", "routes1_z14_550_771": "0000" }
}
EOF
run_script "trail-cells prune takes each set's squares under its own manifest" \
    "$trail_cells" prune routes --environment development --dry-run --against "$cells_work/prune-routes.json"
if expect_status 0 \
    && expect_contains "$output" ", development, routes1_manifest: 2 squares to delete, then the manifest." "the plan" \
    && expect_contains "$output" "leave the hiking-routes layer drawing nothing" "the plan"; then
    pass
fi

run_script "trail-cells prune takes one of the sets and nothing else" \
    "$trail_cells" prune hikes --environment development --dry-run --against "$cells_work/prune-remote.json"
if expect_status 2 && expect_contains "$output" "'hikes' is not a set of squares: graph, places, routes, trails." \
    "the error"; then
    pass
fi

run_script "trail-cells prune only plans against a saved state" \
    "$trail_cells" prune trails --environment development --against "$cells_work/prune-remote.json"
if expect_status 2 && expect_contains "$output" "--against only plans" "the error"; then
    pass
fi

run_script "trail-cells prune says where the key comes from when it has none" \
    env -u OPENHIKES_CLOUDKIT_KEY_ID -u OPENHIKES_CLOUDKIT_KEY_FILE \
    "$trail_cells" prune trails --environment production --dry-run
if expect_status 2 && expect_contains "$output" "OPENHIKES_CLOUDKIT_KEY_ID_PRODUCTION" "the error"; then
    pass
fi

# CloudKit refuses a slightly wrong signature with no word about which part, so
# what the tool signs is checked by openssl, against the public half of a key
# made for this case, over the message Apple's reference spells: the date, the
# body's SHA-256 in base64, and the path.
cells_key="$cells_work/server-key.pem"
openssl ecparam -name prime256v1 -genkey -noout -out "$cells_key" 2>/dev/null
openssl ec -in "$cells_key" -pubout -out "$cells_work/server-key.pub" 2>/dev/null
printf '{"records":[{"recordName":"trails1_manifest"}]}' > "$cells_work/body.json"
cells_subpath="/database/1/iCloud.example/development/public/records/lookup"
cells_date="2026-01-25T22:15:43Z"
run_script "trail-cells signs a request the way CloudKit Web Services verifies one" \
    "$trail_cells" sign --key-id key-1 --key-file "$cells_key" --subpath "$cells_subpath" \
    --date "$cells_date" --body-file "$cells_work/body.json"
if expect_status 0 \
    && expect_contains "$output" "X-Apple-CloudKit-Request-KeyID: key-1" "the headers" \
    && expect_contains "$output" "X-Apple-CloudKit-Request-ISO8601Date: $cells_date" "the headers"; then
    printf '%s\n' "$output" | sed -n 's/^X-Apple-CloudKit-Request-SignatureV1: //p' | base64 -D \
        > "$cells_work/signature.der"
    printf '%s:%s:%s' "$cells_date" "$(openssl dgst -sha256 -binary "$cells_work/body.json" | base64)" \
        "$cells_subpath" > "$cells_work/message.txt"
    if openssl dgst -sha256 -verify "$cells_work/server-key.pub" -signature "$cells_work/signature.der" \
        "$cells_work/message.txt" >/dev/null 2>&1; then
        pass
    else
        fail "openssl does not verify the signature over the message the reference describes" "$output"
    fi
fi

run_script "trail-cells cell names the square a point is in" "$trail_cells" cell 47.715 18.94
if expect_status 0; then
    if [[ "$output" == "trails1_550_795" ]]; then
        pass
    else
        fail "the square is not the one that holds the point" "$output"
    fi
fi

run_script "trail-cells cell rejects a latitude that is not one" "$trail_cells" cell 91 0
if expect_status 2 && expect_contains "$output" "not a latitude and a longitude" "the error"; then
    pass
fi

run_script "trail-cells inspect refuses a file that is not a square" \
    "$trail_cells" inspect "$cells_work/ways.opl"
if expect_status 1 && expect_contains "$output" "error:" "the output"; then
    pass
fi

run_script "trail-cells rejects a command it does not have" "$trail_cells" deploy
if expect_status 2 && expect_contains "$output" "unknown command 'deploy'" "the error"; then
    pass
fi

# build-elevation files the Copernicus DEM's heights into the elevation
# squares. Its source is a folder here rather than the public bucket: one tile
# the tool writes laid out as Copernicus lays theirs out, whose height at a
# post is a hundred metres plus its column, and the empty name of a 90 m tile
# beside it with no 30 m one, which is land the 30 m model withholds.
elevation_source="$cells_work/copernicus"
mkdir -p "$elevation_source"
run_script "trail-cells writes a tile laid out as Copernicus lays theirs out" \
    "$trail_cells" copernicus-fixture "$elevation_source/Copernicus_DSM_COG_10_S90_00_E010_00_DEM.tif" \
    --south -90 --west 10
expect_status 0 && pass
: > "$elevation_source/Copernicus_DSM_COG_30_S90_00_E011_00_DEM.tif"

run_script "trail-cells copernicus-tile reads the tile post for post" \
    "$trail_cells" copernicus-tile "$elevation_source/Copernicus_DSM_COG_10_S90_00_E010_00_DEM.tif" \
    --post 0,0 --post 3599,359
if expect_status 0 \
    && expect_contains "$output" "3600 × 360 posts from -89.0°N 10.0°E" "the tile" \
    && expect_contains "$output" $'0,0\t100.0' "the tile" \
    && expect_contains "$output" $'3599,359\t459.0' "the tile"; then
    pass
fi

elevation_out="$cells_work/elevation"
run_script "trail-cells build-elevation files a degree it reads, and one withheld with no heights" \
    "$trail_cells" build-elevation --out "$elevation_out" --area -90,10,-89,13 --name elevation-20000101-00 \
    --source "$elevation_source" --coarser "$elevation_source" --jobs 2
if expect_status 0 \
    && expect_contains "$output" "Filed 1 degrees and 1 withheld into 128 squares" "the build" \
    && expect_contains "$output" "Not marked complete" "the build" \
    && [[ -f "$elevation_out/elevation-20000101-00.pmtiles" && -f "$elevation_out/archive-build.json" ]]; then
    pass
elif [[ "$status" == 0 ]]; then
    fail "the build left no archive and record" "$(ls "$elevation_out")"
fi

elevation_archive="$elevation_out/elevation-20000101-00.pmtiles"
run_script "trail-cells elevation-height reads a post, the plane between posts, withheld ground and sea" \
    "$trail_cells" elevation-height "$elevation_archive" -89.5 10.5
on_post="$output"
run_script "" "$trail_cells" elevation-height "$elevation_archive" -89.5 10.501388888888889
between="$output"
run_script "" "$trail_cells" elevation-height "$elevation_archive" -89.5 11.5
withheld="$output"
run_script "trail-cells elevation-height reads a post, the plane between posts, withheld ground and sea" \
    "$trail_cells" elevation-height "$elevation_archive" -89.5 12.5
if expect_status 0 \
    && expect_contains "$on_post" $'280.0 m\televation1_1436_1524' "a post" \
    && expect_contains "$between" "280.5 m" "between two posts" \
    && expect_contains "$withheld" "no height" "withheld ground" \
    && expect_contains "$output" "0.0 m" "the sea"; then
    pass
fi

run_script "trail-cells upload-archive refuses an elevation build that is not the whole world" \
    "$trail_cells" upload-archive "$elevation_out"
if expect_status 1 && expect_contains "$output" "is not the whole world" "the error"; then
    pass
fi

# Nor is a build with no --area the whole world when its tiles come from a
# directory: a folder vouches for nothing, and the degrees it leaves out would
# read as sea level once uploaded. Only the public buckets, listed in full, are.
elevation_folder_out="$cells_work/elevation-folder"
run_script "trail-cells build-elevation marks a build from a folder partial, even without --area" \
    "$trail_cells" build-elevation --out "$elevation_folder_out" --name elevation-20000101-01 \
    --source "$elevation_source" --coarser "$elevation_source" --jobs 2
if expect_status 0 \
    && expect_contains "$output" "Filed 1 degrees and 1 withheld" "the build" \
    && expect_contains "$output" "Not marked complete" "the build" \
    && expect_contains "$(cat "$elevation_folder_out/archive-build.json")" '"complete" : false' "the record"; then
    pass
fi
run_script "trail-cells upload-archive refuses an elevation build from a folder" \
    "$trail_cells" upload-archive "$elevation_folder_out"
if expect_status 1 && expect_contains "$output" "is not the whole world" "the error"; then
    pass
fi

# Installed builds of the app read these files, so what the tool makes of the
# fixtures above is held to its digest: a line that changes is a file those
# builds would read another way. A square's file and an archive's tiles are
# unpacked first, and the lengths the packing decides are left out, because
# the system's compressor may pack one body into other bytes on another
# release of macOS. So are the times a build was made at.
cat > "$cells_work/digests.pl" <<'PERL'
use strict;
use warnings;
use Compress::Raw::Zlib;
use Digest::SHA qw(sha256_hex);

sub varint {
    my ($bytes, $at) = @_;
    my ($value, $shift) = (0, 0);
    while (1) {
        my $byte = ord substr($bytes, $$at++, 1);
        $value |= ($byte & 127) << $shift;
        return $value if $byte < 128;
        $shift += 7;
    }
}

# A square's file: four letters and a version, then the body unpacked.
sub unpacked {
    my ($file) = @_;
    my $at = 6;
    my $length = varint($file, \$at);
    my $body = substr($file, $at);
    if (ord(substr($file, 5, 1)) == 1) {
        my $packed = $body;
        my ($inflate) = Compress::Raw::Zlib::Inflate->new(-WindowBits => -MAX_WBITS());
        $inflate->inflate($packed, $body) == Z_STREAM_END or die "a square does not unpack";
    }
    length($body) == $length or die "a square is not as long as it says";
    return substr($file, 0, 5) . $body;
}

# An archive: its header but for where its sections are, its metadata, and
# each tile's id and file.
sub archive {
    my ($file) = @_;
    my ($root, $root_length, $metadata, $metadata_length, $leaves, $leaves_length, $tiles)
        = unpack('x8 Q<7', $file);
    $leaves_length == 0 or die "a fixture's archive has leaf directories";
    my $read = substr($file, 0, 8) . substr($file, 72, 55) . substr($file, $metadata, $metadata_length);
    my ($directory, $at) = (substr($file, $root, $root_length), 0);
    my $count = varint($directory, \$at);
    my @columns = map { [map { varint($directory, \$at) } 1 .. $count] } 1 .. 4;
    my ($id, $end) = (0, 0);
    for my $index (0 .. $count - 1) {
        my ($step, $run, $length, $offset) = map { $_->[$index] } @columns;
        $id += $step;
        $offset = $offset == 0 ? $end : $offset - 1;
        $end = $offset + $length;
        $read .= "\ntile $id $run\n" . unpacked(substr($file, $tiles + $offset, $length));
    }
    return $read;
}

for my $path (@ARGV) {
    open my $handle, '<:raw', $path or die "$path: $!";
    my $file = do { local $/; <$handle> };
    if ($path =~ /\.cell$/) {
        $file = unpacked($file);
    } elsif ($path =~ /\.pmtiles$/) {
        $file = archive($file);
    } else {
        $file =~ s/"(builtAt|packedAt)" : "[^"]*"/"$1"/g;
        $file =~ s/"bytes" : \d+/"bytes"/g;
    }
    print sha256_hex($file), "  $path\n";
}
PERL
cat > "$cells_work/digests.expected" <<'EOF'
4a02a2a894d36ae7d3a91b945fe30f9251ba440fd05007c2add0320e31bf287d  squares/cells/trails1_544_776.cell
14bf23433b881f092e4c47cd3ca97739b3086cfbf639d196b04208652d226012  squares/cells/trails1_550_771.cell
e392b3c648f8dedfae805a70a8f16bf447fd348325222fc6f3b537dabf86f6c0  squares/manifest.json
c5611a0ea2538ba073648e3e2739ed112e81b0dc50792cb3fb68e53b8b6b40fa  routes/cells/routes1_z10_136_194.cell
c5611a0ea2538ba073648e3e2739ed112e81b0dc50792cb3fb68e53b8b6b40fa  routes/cells/routes1_z12_272_388.cell
0e43f86a78c238031dff498993ca77f7bfa87118899fa0bc058c549c2a476aeb  routes/cells/routes1_z12_275_385.cell
a55d2d08da548d72f69d1644e2b7e8673f686756a9d691b0fe42c68875786e15  routes/cells/routes1_z14_544_776.cell
4814ff19fa3064f44a59f5f8404420f2a6a82ede48f2ebdcf7059aea57f48eaa  routes/cells/routes1_z14_550_771.cell
21452bbdec0518527727da6bb5109600309f6b3b7ce8939efa70d19f9c470e67  routes/cells/routes1_z14_551_771.cell
6ccd7ce9491c0a4a10485aeea14caeb7dc57ca4d749459579951e32d39962834  routes/cells/routes1_z7_34_48.cell
d1d1f4e0e912eb32c97121fc04311562c416b8cd4fa3070c99062573339f8a94  routes/routes-manifest.json
600e4aa9eeaa1f77a14460d2530f801337ddbafcb12918518f2c247139a04302  places/cells/places1_136_194.cell
a2e9f7964c0b25f13c2a6c38be7ac93c90381bb02ecf57481566a0b93e2496d8  places/cells/places1_137_192.cell
f50aafc6b30fc9ad73760f826d551f802f8be9d189abb3f0a7500b08d0b0333d  places/cells/places1_137_193.cell
a3cbd4bdc3fc28c21905fffdd475e566705ca4529402974bd2c40fe7dfc6c9c9  places/places-manifest.json
1c8a923bbbd2922ca36f4bbb58e6e14007701c3421d70681ff427b162e3d95b9  graph/cells/graph1_z10_547_357.cell
b3fc0f5a45124e1fec53e0beb99f6ce6a3ec64f02a3c1b079ca66544961f528f  graph/cells/graph1_z10_548_357.cell
20cbf30f4b0812ce1322b3ca59114c7fbf864ffd2e45dda95e6ede3a8ce0de61  graph/graph-manifest.json
6c7d12c3dfd1f05992d5995f8af3a5642cee215bd1c1315ba349e43404fff9b6  routing/archive-build.json
b6ad1ea1d25e47a66d2bcabafa2fdc2a7086a1c37baba815e9eb1ce0d73353ab  routing/routing-20261122-00.pmtiles
75c7174170a44959688a16a8a3225c42a4ec1317895eb76e79c7473742fc43c9  squares.archive/archive-build.json
9259811a7d12a6b2112094cfac586aa2e9987500891297e56fd567a6a377e720  squares.archive/trails-20261112-21.pmtiles
08e5b72a8017ac6e070a7bb6dfb36dcbdd973f36209eedd42427b5d7e5c21f33  routes.archive/archive-build.json
39e7d52316c30255133eaa5d720aa0ac01c4601e5c16af1fc3eddef50b5e5e72  routes.archive/routes-20261112-21.pmtiles
531391600a7cf7898005efb3da739f34a17e966bdafe806d8679f5b70120101b  places.archive/archive-build.json
1117356e2e9721e75f71542c0043f6d83e5c619a5e1f1522a9b80f1967853139  places.archive/places-20261112-21.pmtiles
d46bddaab76bf705c837df2576a1253bafa0f1dbab6c80881b2eeba046f017dd  elevation/archive-build.json
d0e88d31306e109b5e2e18877b79bc8f5001e1462734a962edd9b8a30c9bb481  elevation/elevation-20000101-00.pmtiles
EOF
run_script "trail-cells writes every set's files as the installed builds of the app read them" \
    bash -c 'cd "$1" && /usr/bin/perl digests.pl {squares,routes,places,graph}/{cells/*,*.json} \
        {routing,squares.archive,routes.archive,places.archive,elevation}/*' _ "$cells_work"
if expect_status 0; then
    if [[ "$output" == "$(cat "$cells_work/digests.expected")" ]]; then
        pass
    else
        fail "a file is not what it was" "$(diff "$cells_work/digests.expected" <(printf '%s\n' "$output"))"
    fi
fi

# Scripts/vector-extras.sh builds the extras, and uploads them with the rest of
# the bucket's life further down. The R2 keys are a fixture's, shared by every
# script that signs for the bucket, so nothing here could sign for the real one.
vector_extras="$repository_root/Scripts/vector-extras.sh"
extras_work="$work/vector-extras"
mkdir -p "$extras_work"
cat > "$extras_work/r2.env" <<'EOF'
R2_ACCOUNT_ID=stub-account
R2_ACCESS_KEY_ID=stub-key
R2_SECRET_ACCESS_KEY=stub-secret
R2_BUCKET=stub-bucket
EOF

# The build cuts the planet twice in its scratch directory — the points and
# lines once, the areas whose names it keeps once and then the named ones among
# those, because osmium cannot ask for a kind and a name at once — and merges
# the two into the one file Planetiler reads. It hands Planetiler the same
# scratch directory and removes it after, and what a work directory passed in
# already holds is not its to remove: a `tmp` of the caller's own, or another
# build's scratch files. The stub writes a file into the scratch directory it
# is given, and the archive it is asked for.
cat > "$stub_bin/planetiler" <<'STUB'
#!/usr/bin/env bash
printf 'planetiler %s\n' "$*" >> "$STUB_CALL_LOG"
for argument in "$@"; do
    case "$argument" in
        --output=*) : > "${argument#--output=}" ;;
        --tmpdir=*) mkdir -p "${argument#--tmpdir=}" && : > "${argument#--tmpdir=}/scratch" ;;
    esac
done
STUB
chmod +x "$stub_bin/planetiler"
extras_build="$extras_work/build"
mkdir -p "$extras_build/tmp"
printf 'keep' > "$extras_build/tmp/keep"
printf 'planet' > "$extras_work/planet.osm.pbf"

STUB_OSMIUM_TIMESTAMP="2026-11-17T21:00:00Z" \
    run_script "vector-extras build cuts the points and the named areas, merges them, and removes only its scratch" \
    "$vector_extras" build "$extras_work/planet.osm.pbf" "$extras_build"
leftover_scratch="$(find "$extras_build" -maxdepth 1 -name 'tmp.*')"
extras_scratch="$(sed -nE 's/.*--tmpdir=([^ ]+).*/\1/p' <<< "$calls")"
extras_steps="osmium fileinfo --get header.option.osmosis_replication_timestamp $extras_work/planet.osm.pbf
osmium tags-filter $extras_work/planet.osm.pbf --expressions=$repository_root/Scripts/lib/vector-extras.filter \
--output=$extras_scratch/points.osm.pbf --overwrite
osmium tags-filter $extras_work/planet.osm.pbf --expressions=$repository_root/Scripts/lib/vector-extras-areas.filter \
--output=$extras_scratch/areas.osm.pbf --overwrite
osmium tags-filter $extras_scratch/areas.osm.pbf wr/name --output=$extras_scratch/named-areas.osm.pbf --overwrite
osmium merge $extras_scratch/points.osm.pbf $extras_scratch/named-areas.osm.pbf \
--output=$extras_build/extras.osm.pbf --overwrite"
if expect_status 0 \
    && expect_contains "$output" "built $extras_build/extras-20261117-21.pmtiles" "the output" \
    && expect_contains "$calls" "--tmpdir=$extras_build/tmp." "the recorded calls" \
    && expect_contains "$calls" "--osm_path=$extras_build/extras.osm.pbf" "the recorded calls"; then
    if [[ "$(grep '^osmium ' <<< "$calls")" != "$extras_steps" ]]; then
        fail "osmium was not handed the two cuts and the merge, in that order" "$calls"
    elif [[ ! -f "$extras_build/tmp/keep" ]]; then
        fail "the work directory's own tmp was removed"
    elif [[ -n "$leftover_scratch" ]]; then
        fail "the build left its scratch directory behind" "$leftover_scratch"
    else
        pass
    fi
fi

# `selftest` cuts a made-up world with the app's PMTiles reader and country
# manifest, compiled as they stand, and reads the cut back. The tool is compiled
# into the work directory, and nothing here reaches the bucket.
offline_countries="$repository_root/Scripts/offline-countries.sh"
export OPENHIKES_OFFLINE_COUNTRIES_BUILD="$work/offline-countries"
run_script "offline-countries selftest cuts an archive with the app's reader and reads it back" \
    "$offline_countries" selftest
if expect_status 0 \
    && expect_contains "$output" "offline-countries: selftest passed" "the output"; then
    pass
fi

# Natural Earth's files for the cases below: two whole countries, and a region
# or two of each country Scripts/lib/offline-countries.json splits, all the same
# triangle.
area_files="$work/offline-countries-areas"
mkdir -p "$area_files"
write_features() {
    local file="$1" properties features=""
    shift
    for properties in "$@"; do
        features+="${features:+,}{\"properties\": {$properties}, \"geometry\": {\"type\": \"Polygon\","
        features+="\"coordinates\": [[[14, 46], [15, 46], [15, 47], [14, 46]]]}}"
    done
    printf '{"features": [%s]}\n' "$features" > "$file"
}
write_features "$area_files/countries.geojson" '"ISO_A2_EH": "AT"' '"ISO_A2_EH": "SI"'
write_features "$area_files/regions.geojson" '"iso_a2": "CA", "iso_3166_2": "CA-BC"' \
    '"iso_a2": "RU", "iso_3166_2": "RU-MOW"' '"iso_a2": "US", "iso_3166_2": "US-CA"' \
    '"iso_a2": "US", "iso_3166_2": "US-CO"'
area_options=(--countries "$repository_root/Scripts/lib/offline-countries.json"
    --outlines "$area_files/countries.geojson" --regions "$area_files/regions.geojson")

# A margin that is no number, or is left out, stops the run before any archive
# is opened: cut along another, an area would be written down with a margin it
# does not have. One that is a number goes on, here to the archive that is not
# there.
offline_tool="$OPENHIKES_OFFLINE_COUNTRIES_BUILD/offline-countries"
for margin in 5,5 "5 km" ""; do
    run_script "offline-countries refuses a margin of '$margin' for the map" \
        "$offline_tool" build --planet "$work/no-archive.pmtiles" --margin-km "$margin"
    if expect_status 1 \
        && expect_contains "$output" "--margin-km is $margin, not a number of kilometres" "the error"; then
        pass
    fi
done
for margin in 3 5.5; do
    run_script "offline-countries takes a margin of $margin for the map" \
        "$offline_tool" build --planet "$work/no-archive.pmtiles" --margin-km "$margin" "${area_options[@]}"
    if expect_status 1 \
        && expect_absent "$output" "not a number of kilometres" "the error" \
        && expect_contains "$output" "no-archive.pmtiles" "the error"; then
        pass
    fi
done
# One value is enough to show that a set's margin is read as the map's is.
for margin_of in trails elevation routing places; do
    run_script "offline-countries refuses a margin of '5,5' for the $margin_of" \
        "$offline_tool" "$margin_of" "--$margin_of" "$work/no-archive.pmtiles" "--$margin_of-margin-km" 5,5
    if expect_status 1 \
        && expect_contains "$output" "--$margin_of-margin-km is 5,5, not a number of kilometres" "the error"; then
        pass
    fi
done
run_script "offline-countries names the map's margin when it is not given" \
    "$offline_tool" build --planet "$work/no-archive.pmtiles"
if expect_status 1 && expect_contains "$output" "--margin-km is required" "the error"; then
    pass
fi
for cut_command in "build --margin-km 3" trails; do
    # shellcheck disable=SC2086
    run_script "offline-countries ${cut_command%% *} names a set's margin when it is not given" \
        "$offline_tool" $cut_command --planet "$work/no-archive.pmtiles" --trails "$work/no-archive.pmtiles"
    if expect_status 1 && expect_contains "$output" "--trails-margin-km is required" "the error"; then
        pass
    fi
done

# A code that is no area's stops every cut before its archive is opened, named,
# even beside a good one: left out in silence, its area would read as cut. For a
# set of squares, which only goes beside a build, so does one of an area the
# server has no build of. A split country's code stands for its regions, here
# the one the server lists.
cat > "$area_files/listed.json" <<'EOF'
{"version": 1, "countries": [{"id": "US-CA", "group": "US", "build": "20261117", "schema": 4, "names": {},
  "bounds": {"west": 14, "south": 46, "east": 15, "north": 47}, "outline": [], "files": []}]}
EOF
for cut_command in build trails elevation routing places; do
    cut_arguments=("$cut_command" "${area_options[@]}" --manifest "$area_files/listed.json" --out "$area_files/out"
        --margin-km 3 --planet "$work/no-archive.pmtiles")
    only=US,ZZ,QQ refusal='no area goes by "ZZ", "QQ";'
    if [[ "$cut_command" != build ]]; then
        cut_arguments+=("--$cut_command" "$work/no-archive.pmtiles" "--$cut_command-margin-km" 5)
        only=US,SI,ZZ refusal='the server lists no build of "SI", "ZZ" to add to;'
    fi
    run_script "offline-countries $cut_command names every code it has nothing to cut for" \
        "$offline_tool" "${cut_arguments[@]}" --only "$only"
    if expect_status 1 && expect_contains "$output" "$refusal" "the error"; then pass; fi
    run_script "offline-countries $cut_command takes a split country's code" \
        "$offline_tool" "${cut_arguments[@]}" --only US
    if expect_status 1 && expect_contains "$output" "no-archive.pmtiles" "the error"; then pass; fi
done

run_script "offline-countries prints its usage for a command it does not know" \
    "$offline_countries" upload-everything
if expect_status 2 \
    && expect_contains "$output" "Scripts/offline-countries.sh selftest" "the usage"; then
    pass
fi

# The upload publishes each file's SHA-256 in the manifest, and the app throws
# away a download that does not match it, so a name already in the bucket is
# reused only for the same bytes. `curl` is a stub again, answering a HEAD
# with the headers in STUB_CURL_HEADERS (a 404 when empty), and every HEAD
# after the first with STUB_CURL_HEADERS_THEN where that is set, a GET of an
# archive with STUB_CURL_BODY, the manifest's GET with a 404, and the PUTs in
# turn with the codes in STUB_CURL_PUTS (the last one again once they run
# out; 200 when it is empty), as `-w "%{http_code}"` prints them.
cat > "$stub_bin/curl" <<'STUB'
#!/usr/bin/env bash
printf 'curl %s\n' "$*" >> "$STUB_CALL_LOG"
if [[ " $* " == *" -I "* ]]; then
    if [[ -n "${STUB_CURL_HEADERS_THEN:-}" ]] && (( $(grep -c -- ' -I ' "$STUB_CALL_LOG") > 1 )); then
        printf '%b' "$STUB_CURL_HEADERS_THEN"
    else
        printf '%b' "${STUB_CURL_HEADERS:-HTTP/1.1 404 Not Found\r\n\r\n}"
    fi
elif [[ " $* " == *" -T "* ]]; then
    read -r -a answers <<< "${STUB_CURL_PUTS:-200}"
    put="$(grep -c -- ' -T ' "$STUB_CALL_LOG")"
    (( put <= ${#answers[@]} )) || put="${#answers[@]}"
    printf '%s' "${answers[put - 1]}"
elif [[ " $* " == *"manifest.json"* ]]; then
    printf '404'
elif [[ " $* " == *".pmtiles"* ]]; then
    printf '%s' "$STUB_CURL_BODY"
else
    echo "stub curl: no answer for '$*'" >&2
    exit 64
fi
STUB
chmod +x "$stub_bin/curl"
countries_work="$work/offline-countries-upload"
mkdir -p "$countries_work/out"
printf 'archive' > "$countries_work/out/SI-20261117.pmtiles"
country_sha256="$(shasum -a 256 "$countries_work/out/SI-20261117.pmtiles" | cut -d ' ' -f 1)"
cat > "$countries_work/out/manifest.json" <<EOF
{"version": 1, "countries": [{"id": "SI", "build": "20261117", "schema": 4, "names": {},
  "bounds": {"west": 13.3, "south": 45.4, "east": 16.6, "north": 46.9},
  "outline": [[[13.3, 45.4], [16.6, 45.4], [16.6, 46.9], [13.3, 46.9], [13.3, 45.4]]],
  "files": [{"role": "basemap", "path": "countries/SI-20261117.pmtiles", "bytes": 7,
    "sha256": "$country_sha256", "minimumZoom": 0, "maximumZoom": 15}]}]}
EOF
cp "$extras_work/r2.env" "$countries_work/r2.env"

OPENHIKES_R2_ENV="$countries_work/r2.env" OPENHIKES_R2_MIB_PER_SECOND=40 \
    run_script "offline-countries upload names a new archive's SHA-256 beside it, no faster than it is told" \
    "$offline_countries" upload "$countries_work/out"
if expect_status 0 \
    && expect_contains "$calls" "-H x-amz-meta-sha256: $country_sha256 -T $countries_work/out/SI-20261117.pmtiles" \
        "the upload" \
    && expect_contains "$calls" "--limit-rate 41943040" "the upload" \
    && expect_contains "$output" "wrote countries/manifest.json" "the output"; then
    pass
fi

OPENHIKES_R2_ENV="$countries_work/r2.env" \
    STUB_CURL_HEADERS="HTTP/1.1 200 OK\r\nContent-Length: 7\r\nx-amz-meta-sha256: $country_sha256\r\n\r\n" \
    run_script "offline-countries upload reuses an archive the bucket names the same SHA-256 for" \
    "$offline_countries" upload "$countries_work/out"
if expect_status 0 \
    && expect_contains "$output" "countries/SI-20261117.pmtiles is already there" "the output" \
    && expect_absent "$calls" "-T $countries_work/out/SI-20261117.pmtiles" "the requests" \
    && expect_absent "$calls" "-f https://" "the requests" \
    && expect_contains "$output" "wrote countries/manifest.json" "the output"; then
    pass
fi

OPENHIKES_R2_ENV="$countries_work/r2.env" \
    STUB_CURL_HEADERS="HTTP/1.1 200 OK\r\nContent-Length: 7\r\n\r\n" STUB_CURL_BODY="archive" \
    run_script "offline-countries upload reads back an archive put there without its SHA-256, and reuses the same bytes" \
    "$offline_countries" upload "$countries_work/out"
if expect_status 0 \
    && expect_contains "$calls" "-f https://stub-account.r2.cloudflarestorage.com/stub-bucket/countries/SI-20261117.pmtiles" \
        "the requests" \
    && expect_contains "$output" "countries/SI-20261117.pmtiles is already there" "the output"; then
    pass
fi

OPENHIKES_R2_ENV="$countries_work/r2.env" \
    STUB_CURL_HEADERS="HTTP/1.1 200 OK\r\nContent-Length: 7\r\n\r\n" STUB_CURL_BODY="ARCHIVE" \
    run_script "offline-countries upload refuses an archive the bucket holds with other bytes of the same size" \
    "$offline_countries" upload "$countries_work/out"
if expect_status 1 \
    && expect_contains "$output" "countries/SI-20261117.pmtiles is in the bucket with other bytes" "the error" \
    && expect_absent "$calls" "manifest.json" "the requests"; then
    pass
fi

OPENHIKES_R2_ENV="$countries_work/r2.env" \
    STUB_CURL_HEADERS="HTTP/1.1 200 OK\r\nContent-Length: 7\r\nx-amz-meta-sha256: 0000\r\n\r\n" \
    run_script "offline-countries upload refuses an archive the bucket names another SHA-256 for" \
    "$offline_countries" upload "$countries_work/out"
if expect_status 1 \
    && expect_contains "$output" "countries/SI-20261117.pmtiles is in the bucket with other bytes" "the error" \
    && expect_absent "$calls" "manifest.json" "the requests"; then
    pass
fi

# HTTP/2 names its headers in lower case and gives its status no words.
OPENHIKES_R2_ENV="$countries_work/r2.env" \
    STUB_CURL_HEADERS="HTTP/2 200 \r\ncontent-length: 7\r\nx-amz-meta-sha256: $country_sha256\r\n\r\n" \
    run_script "offline-countries upload reads an answer over HTTP/2" \
    "$offline_countries" upload "$countries_work/out"
if expect_status 0 \
    && expect_contains "$output" "countries/SI-20261117.pmtiles is already there" "the output" \
    && expect_absent "$calls" "-T $countries_work/out/SI-20261117.pmtiles" "the requests"; then
    pass
fi

busy="HTTP/1.1 503 Service Unavailable\r\nContent-Length: 0\r\n\r\n"
OPENHIKES_R2_ENV="$countries_work/r2.env" \
    STUB_CURL_HEADERS="${busy}HTTP/1.1 200 OK\r\nContent-Length: 7\r\nx-amz-meta-sha256: $country_sha256\r\n\r\n" \
    run_script "offline-countries upload goes by R2's last answer to a HEAD it had to ask again" \
    "$offline_countries" upload "$countries_work/out"
if expect_status 0 \
    && expect_contains "$output" "countries/SI-20261117.pmtiles is already there" "the output" \
    && expect_absent "$calls" "-T $countries_work/out/SI-20261117.pmtiles" "the requests"; then
    pass
fi

OPENHIKES_R2_ENV="$countries_work/r2.env" STUB_CURL_HEADERS="${busy}HTTP/1.1 403 Forbidden\r\n\r\n" \
    run_script "offline-countries upload stops at a HEAD that R2 refuses once asked again" \
    "$offline_countries" upload "$countries_work/out"
if expect_status 1 \
    && expect_contains "$output" "R2 answered 403 when asked for countries/SI-20261117.pmtiles" "the error" \
    && expect_absent "$calls" " -T " "the requests"; then
    pass
fi

# The bucket's answer without the size the caller needs is no match.
OPENHIKES_R2_ENV="$countries_work/r2.env" STUB_CURL_HEADERS="HTTP/1.1 200 OK\r\n\r\n" \
    run_script "offline-countries upload refuses an answer that names no size" \
    "$offline_countries" upload "$countries_work/out"
if expect_status 1 \
    && expect_contains "$output" "is in the bucket at  bytes" "the error" \
    && expect_absent "$calls" " -T " "the requests"; then
    pass
fi

# What the readers print, brackets around it so that a carriage return left at
# a line's end, or the ETag's quotes, would show.
run_script "head_status and head_field read a value whole, and print nothing for a header that is not there" \
    bash -c 'source "$1"
        head="$(printf "HTTP/2 200 \r\netag: \"abc-2\"\r\nContent-Length: 7\r\n\r\n")"
        printf "[%s]" "$(head_status <<< "$head")" "$(head_field etag <<< "$head")" \
            "$(head_field content-length <<< "$head")" "$(head_field x-amz-meta-sha256 <<< "$head")" \
            "$(head_status < /dev/null)"' _ "$repository_root/Scripts/lib/r2.sh"
if expect_status 0 && expect_contains "$output" "[200][abc-2][7][][]" "the output"; then
    pass
fi

run_script "head_status and head_field read the last of several answers, and nothing out of the ones before it" \
    bash -c 'source "$1"
        head="$(printf "HTTP/2 503 \r\nretry-after: 1\r\ncontent-length: 0\r\n\r\nHTTP/2 200 \r\ncontent-length: 7\r\n\r\n")"
        printf "[%s]" "$(head_status <<< "$head")" "$(head_field content-length <<< "$head")" \
            "$(head_field retry-after <<< "$head")"' _ "$repository_root/Scripts/lib/r2.sh"
if expect_status 0 && expect_contains "$output" "[200][7][]" "the output"; then
    pass
fi

# R2 answers a 500 now and then across a world of uploads. The upload asks
# again, and gives up only on a server that keeps failing.
OPENHIKES_R2_ENV="$countries_work/r2.env" OPENHIKES_R2_RETRY_SECONDS=0 STUB_CURL_PUTS="500 200" \
    run_script "offline-countries upload asks R2 again after a server error" \
    "$offline_countries" upload "$countries_work/out"
if expect_status 0 \
    && expect_contains "$output" "uploaded countries/SI-20261117.pmtiles" "the output" \
    && expect_contains "$output" "wrote countries/manifest.json" "the output"; then
    if [[ "$(grep -c -- "-T $countries_work/out/SI-20261117.pmtiles" <<< "$calls")" != 2 ]]; then
        fail "the archive was not sent twice" "$calls"
    else
        pass
    fi
fi

# A connection that closes after R2's `100 Continue` leaves curl a status of 100
# and no answer: asked again, as a failed connection is.
OPENHIKES_R2_ENV="$countries_work/r2.env" OPENHIKES_R2_RETRY_SECONDS=0 STUB_CURL_PUTS="100 200" \
    run_script "offline-countries upload asks R2 again after a connection closed on 100 Continue" \
    "$offline_countries" upload "$countries_work/out"
if expect_status 0 \
    && expect_contains "$output" "uploaded countries/SI-20261117.pmtiles" "the output" \
    && expect_contains "$output" "wrote countries/manifest.json" "the output"; then
    if [[ "$(grep -c -- "-T $countries_work/out/SI-20261117.pmtiles" <<< "$calls")" != 2 ]]; then
        fail "the archive was not sent twice" "$calls"
    else
        pass
    fi
fi

OPENHIKES_R2_ENV="$countries_work/r2.env" OPENHIKES_R2_RETRY_SECONDS=0 STUB_CURL_PUTS="500 412 200" \
    STUB_CURL_HEADERS_THEN="HTTP/1.1 200 OK\r\nContent-Length: 7\r\nx-amz-meta-sha256: $country_sha256\r\n\r\n" \
    run_script "offline-countries upload takes a retry's 412 as its own attempt landing when the digest is this file's" \
    "$offline_countries" upload "$countries_work/out"
if expect_status 0 \
    && expect_contains "$output" "uploaded countries/SI-20261117.pmtiles" "the output" \
    && expect_contains "$output" "wrote countries/manifest.json" "the output"; then
    pass
fi

OPENHIKES_R2_ENV="$countries_work/r2.env" OPENHIKES_R2_RETRY_SECONDS=0 STUB_CURL_PUTS="500" \
    run_script "offline-countries upload gives up on a server that keeps failing" \
    "$offline_countries" upload "$countries_work/out"
if expect_status 1 \
    && expect_contains "$output" "R2 answered 500 to the upload of countries/SI-20261117.pmtiles" "the error" \
    && expect_absent "$calls" "manifest.json" "the requests"; then
    pass
fi

# A cut that adds a file to a build already up (`trails`) lists the build's
# other files without holding them, so the bucket has to hold each of those
# as listed, and only the new one goes up.
mkdir -p "$countries_work/trails"
printf 'trails' > "$countries_work/trails/SI-trails-20261117.pmtiles"
trails_sha256="$(shasum -a 256 "$countries_work/trails/SI-trails-20261117.pmtiles" | cut -d ' ' -f 1)"
cat > "$countries_work/trails/manifest.json" <<EOF
{"version": 1, "countries": [{"id": "SI", "build": "20261117", "schema": 4, "names": {},
  "bounds": {"west": 13.3, "south": 45.4, "east": 16.6, "north": 46.9},
  "outline": [[[13.3, 45.4], [16.6, 45.4], [16.6, 46.9], [13.3, 46.9], [13.3, 45.4]]],
  "files": [{"role": "basemap", "path": "countries/SI-20261117.pmtiles", "bytes": 7,
    "sha256": "$country_sha256", "minimumZoom": 0, "maximumZoom": 15},
   {"role": "trails", "path": "countries/SI-trails-20261117.pmtiles", "bytes": 6,
    "sha256": "$trails_sha256", "minimumZoom": 11, "maximumZoom": 11}]}]}
EOF
OPENHIKES_R2_ENV="$countries_work/r2.env" \
    STUB_CURL_HEADERS="HTTP/1.1 200 OK\r\nContent-Length: 7\r\nx-amz-meta-sha256: $country_sha256\r\n\r\n" \
    STUB_CURL_HEADERS_THEN="HTTP/1.1 404 Not Found\r\n\r\n" \
    run_script "offline-countries upload puts up the file a cut adds, beside the build's others in the bucket" \
    "$offline_countries" upload "$countries_work/trails"
if expect_status 0 \
    && expect_contains "$output" "countries/SI-20261117.pmtiles is already there" "the output" \
    && expect_contains "$calls" "-H x-amz-meta-sha256: $trails_sha256 -T $countries_work/trails/SI-trails-20261117.pmtiles" \
        "the upload" \
    && expect_contains "$output" "wrote countries/manifest.json" "the output"; then
    pass
fi

for answer in "HTTP/1.1 404 Not Found\r\n\r\n" \
    "HTTP/1.1 200 OK\r\nContent-Length: 7\r\nx-amz-meta-sha256: 0000\r\n\r\n"; do
    OPENHIKES_R2_ENV="$countries_work/r2.env" STUB_CURL_HEADERS="$answer" \
        run_script "offline-countries upload refuses to list a file it does not hold that the bucket lacks or holds otherwise" \
        "$offline_countries" upload "$countries_work/trails"
    if expect_status 1 \
        && expect_contains "$output" "SI-20261117.pmtiles" "the error" \
        && expect_absent "$calls" " -T " "the requests"; then
        pass
    fi
done

# The upload merges its build into the server's manifest, where an area's
# build only ever rises: prune deletes the files of a build the manifest has
# moved past, so a manifest that went back to one would list deleted files.
sed 's/20261117/20261118/g' "$countries_work/out/manifest.json" > "$countries_work/later.json"
run_script "offline-countries merge puts a later build over the server's" \
    "$OPENHIKES_OFFLINE_COUNTRIES_BUILD/offline-countries" merge --server "$countries_work/out/manifest.json" \
    --build "$countries_work/later.json" --out "$countries_work/merged.json"
if expect_status 0 \
    && expect_contains "$(cat "$countries_work/merged.json")" '"build":"20261118"' "the merged manifest"; then
    pass
fi

# A directory cut before `trails` was added to its build still uploads, every
# file it holds being the bucket's: merged as it is, it would take the trails
# off the list while their file stayed in the bucket.
run_script "offline-countries merge keeps a file the server lists for the same build" \
    "$OPENHIKES_OFFLINE_COUNTRIES_BUILD/offline-countries" merge --server "$countries_work/trails/manifest.json" \
    --build "$countries_work/out/manifest.json" --out "$countries_work/same-build.json"
if expect_status 0; then
    same_build_roles="$(grep -o '"role":"[a-z-]*"' "$countries_work/same-build.json" | tr '\n' ' ')"
    if [[ "$same_build_roles" == '"role":"basemap" "role":"trails" ' ]]; then
        pass
    else
        fail "the merged manifest does not list the basemap and the trails, once each" "$same_build_roles"
    fi
fi

head -c 40 "$countries_work/later.json" > "$countries_work/cut-short.json"
run_script "offline-countries merge refuses a server manifest it cannot read, rather than starting from none" \
    "$OPENHIKES_OFFLINE_COUNTRIES_BUILD/offline-countries" merge --server "$countries_work/cut-short.json" \
    --build "$countries_work/later.json" --out "$countries_work/unread.json"
if expect_status 1; then
    if [[ -f "$countries_work/unread.json" ]]; then
        fail "a merged manifest was written" "$(cat "$countries_work/unread.json")"
    else
        pass
    fi
fi

# The app reads a file of a role it does not know out of the list, but the
# tool writes the list back: read that way, the merge of one area would drop
# that file from every other.
routes_file='{"role": "routes", "path": "countries\/SI-routes-20261117.pmtiles", "bytes": 5,'
routes_file+=' "sha256": "9f86d081", "minimumZoom": 0, "maximumZoom": 14}'
sed "s/\"files\": \\[{/\"files\": [$routes_file, {/" \
    "$countries_work/out/manifest.json" > "$countries_work/routes.json"
sed 's/"SI"/"AT"/; s/SI-20261117/AT-20261117/' "$countries_work/out/manifest.json" > "$countries_work/austria.json"
run_script "offline-countries merge refuses a server manifest with a file of a role it does not know" \
    "$OPENHIKES_OFFLINE_COUNTRIES_BUILD/offline-countries" merge --server "$countries_work/routes.json" \
    --build "$countries_work/austria.json" --out "$countries_work/dropped.json"
if ! grep -q '"role": "routes"' "$countries_work/routes.json"; then
    fail "the server manifest the case reads has no routes file" "$(cat "$countries_work/routes.json")"
elif expect_status 1; then
    if [[ -f "$countries_work/dropped.json" ]]; then
        fail "a merged manifest was written" "$(cat "$countries_work/dropped.json")"
    else
        pass
    fi
fi

rm -f "$countries_work/merged.json"
run_script "offline-countries merge refuses a build earlier than the server's" \
    "$OPENHIKES_OFFLINE_COUNTRIES_BUILD/offline-countries" merge --server "$countries_work/later.json" \
    --build "$countries_work/out/manifest.json" --out "$countries_work/merged.json"
if expect_status 1 \
    && expect_contains "$output" "the server lists build 20261118 of SI, later than this 20261117" "the error"; then
    if [[ -f "$countries_work/merged.json" ]]; then
        fail "a merged manifest was written"
    else
        pass
    fi
fi

# `publish` goes on from the areas it has listed done, so every run of one list
# has to cut from the same files along the same margin into the same bucket,
# or one build would mix two. Each case stops before it cuts anything: the
# list's settings are refused, or the tool, built into a directory of its own,
# fails to compile, which must stop the run rather than read as no areas left.
publish_build="$work/offline-countries-publish"
bundled_manifest="$repository_root/OpenHikes/Tiles/Vector/VectorTileArchiveManifest.json"
publish_list="$publish_build/publish-$(plutil -extract basemaps.0.name raw -o - "$bundled_manifest")"
publish_list+="-$(plutil -extract extras.0.name raw -o - "$bundled_manifest")"
mkdir -p "$publish_list"
printf 'planet' > "$publish_build/planet.pmtiles"
printf 'extras' > "$publish_build/extras.pmtiles"
printf 'trails' > "$publish_build/trails.pmtiles"
printf 'elevation' > "$publish_build/elevation.pmtiles"
printf 'routing' > "$publish_build/routing.pmtiles"
printf 'places' > "$publish_build/places.pmtiles"
printf 'AT\n' > "$publish_list/done.txt"
publish_settings="$(printf '%s\n' "planet $publish_build/planet.pmtiles, 6 bytes" \
    "extras $publish_build/extras.pmtiles, 6 bytes" "margin 3 km" \
    "trails $publish_build/trails.pmtiles, 6 bytes" "trails margin 50 km" \
    "elevation $publish_build/elevation.pmtiles, 9 bytes" "elevation margin 5 km" \
    "routing $publish_build/routing.pmtiles, 7 bytes" "routing margin 5 km" \
    "places $publish_build/places.pmtiles, 6 bytes" "places margin 15 km" \
    "bucket stub-account/stub-bucket")"
printf '%s\n' "$publish_settings" > "$publish_list/settings.txt"

OPENHIKES_R2_ENV="$countries_work/r2.env" OPENHIKES_OFFLINE_COUNTRIES_BUILD="$publish_build" \
    run_script "offline-countries publish refuses to go on with another margin than the list was started with" \
    "$offline_countries" publish --planet "$publish_build/planet.pmtiles" --extras "$publish_build/extras.pmtiles" \
    --trails "$publish_build/trails.pmtiles" --elevation "$publish_build/elevation.pmtiles" \
    --routing "$publish_build/routing.pmtiles" --places "$publish_build/places.pmtiles" --margin-km 5
if expect_status 1 \
    && expect_contains "$output" "lists areas put up with other settings than these" "the error" \
    && expect_contains "$output" "margin 5 km" "the error" \
    && expect_contains "$output" "margin 3 km" "the error" \
    && expect_absent "$output" "areas to publish" "the output"; then
    pass
fi

rm "$publish_list/settings.txt"
OPENHIKES_R2_ENV="$countries_work/r2.env" OPENHIKES_OFFLINE_COUNTRIES_BUILD="$publish_build" \
    run_script "offline-countries publish refuses a list of areas with no settings beside it" \
    "$offline_countries" publish --planet "$publish_build/planet.pmtiles" --extras "$publish_build/extras.pmtiles" \
    --trails "$publish_build/trails.pmtiles" --elevation "$publish_build/elevation.pmtiles" \
    --routing "$publish_build/routing.pmtiles" --places "$publish_build/places.pmtiles"
if expect_status 1 \
    && expect_contains "$output" "(none recorded)" "the error" \
    && expect_absent "$output" "areas to publish" "the output"; then
    pass
fi

printf '%s\n' "$publish_settings" > "$publish_list/settings.txt"
printf '#!/bin/sh\nexit 1\n' > "$stub_bin/swiftc"
chmod +x "$stub_bin/swiftc"
OPENHIKES_R2_ENV="$countries_work/r2.env" OPENHIKES_OFFLINE_COUNTRIES_BUILD="$publish_build" \
    run_script "offline-countries publish stops when it cannot list the areas" \
    "$offline_countries" publish --planet "$publish_build/planet.pmtiles" --extras "$publish_build/extras.pmtiles" \
    --trails "$publish_build/trails.pmtiles" --elevation "$publish_build/elevation.pmtiles" \
    --routing "$publish_build/routing.pmtiles" --places "$publish_build/places.pmtiles"
rm "$stub_bin/swiftc"
if expect_status 1 \
    && expect_contains "$output" "the tool did not compile" "the error" \
    && expect_contains "$output" "could not list the areas; nothing was published" "the error" \
    && expect_absent "$output" "every area is up" "the output"; then
    pass
fi

# Which file and which margin of each set reach the tool, from `publish`
# through `build`, and from the command that adds a set to the areas already
# listed. `swiftc` writes a recording tool, whose `--name value` pairs are
# logged sorted, and which leaves `areas` to the real one; `curl` answers a
# HEAD with a 404 and everything else with a 200; and `shasum` vouches for the
# cases' own files in place of Natural Earth's, in a home folder of their own.
cat > "$stub_bin/swiftc" <<'STUB'
#!/usr/bin/env bash
while [[ "$1" != "-o" ]]; do shift; done
cat > "$2" <<'TOOL'
#!/usr/bin/env bash
command="$1"
shift
printf 'tool %s %s\n' "$command" "$(printf '%s\n' "$@" | paste -d ' ' - - | sort | tr '\n' ' ')" >> "$STUB_CALL_LOG"
case "$command" in
    areas) exec "$STUB_REAL_OFFLINE_TOOL" areas "$@" ;;
    build)
        while [[ "$1" != "--out" ]]; do shift; done
        mkdir -p "$2"
        printf '{}' > "$2/manifest.json"
        printf 'archive' > "$2/SI-20261117.pmtiles"
        ;;
    files) printf 'countries/SI-20261117.pmtiles\t7\t%s\n' "$(printf 'archive' | /usr/bin/shasum -a 256 | cut -d ' ' -f 1)" ;;
esac
TOOL
chmod +x "$2"
STUB
cat > "$stub_bin/curl" <<'STUB'
#!/usr/bin/env bash
printf 'curl %s\n' "$*" >> "$STUB_CALL_LOG"
if [[ " $* " == *" -I "* ]]; then printf 'HTTP/1.1 404 Not Found\r\n\r\n'; else printf '200'; fi
STUB
cat > "$stub_bin/shasum" <<'STUB'
#!/usr/bin/env bash
case "$*" in
    *ne_50m_admin_0_countries-*) echo "$STUB_OUTLINES_SHA256  countries" ;;
    *ne_10m_admin_1_states_provinces-*) echo "$STUB_REGIONS_SHA256  regions" ;;
    *) exec /usr/bin/shasum "$@" ;;
esac
STUB
chmod +x "$stub_bin/swiftc" "$stub_bin/curl" "$stub_bin/shasum"
cut_work="$work/offline-countries-cut"
cut_cache="$cut_work/home/Library/Caches/OpenHikes/offline-countries"
mkdir -p "$cut_cache"
cp "$area_files/countries.geojson" "$cut_cache/ne_50m_admin_0_countries-5.1.2.geojson"
cp "$area_files/regions.geojson" "$cut_cache/ne_10m_admin_1_states_provinces-5.1.2.geojson"
run_cut() {
    STUB_OUTLINES_SHA256="$(sed -n 's/^outlines_sha256="\(.*\)"$/\1/p' "$offline_countries")" \
        STUB_REGIONS_SHA256="$(sed -n 's/^regions_sha256="\(.*\)"$/\1/p' "$offline_countries")" \
        STUB_REAL_OFFLINE_TOOL="$offline_tool" HOME="$cut_work/home" OPENHIKES_R2_ENV="$countries_work/r2.env" \
        OPENHIKES_OFFLINE_COUNTRIES_BUILD="$cut_work/build" run_script "$@"
}
publish_command=("$offline_countries" publish --batch 3 --margin-km 4
    --planet "$publish_build/planet.pmtiles" --extras "$publish_build/extras.pmtiles"
    --trails "$publish_build/trails.pmtiles" --trails-margin-km 41.5
    --elevation "$publish_build/elevation.pmtiles"
    --routing "$publish_build/routing.pmtiles" --routing-margin-km 7
    --places "$publish_build/places.pmtiles" --places-margin-km 16)

# Refused before the list is begun, a code that is no area's cannot end in
# "every area is up".
for only in ZZ SI,ZZ si SI,; do
    run_cut "offline-countries publish refuses '$only', which no area goes by" "${publish_command[@]}" --only "$only"
    if expect_status 1 \
        && expect_contains "$output" "no area goes by \"${only#SI,}\";" "the error" \
        && expect_absent "$output" "every area is up" "the output" \
        && expect_absent "$calls" "tool build" "the calls" \
        && expect_absent "$calls" " -T " "the calls"; then
        if compgen -G "$cut_work/build/publish-*" > /dev/null; then fail "began the list"; else pass; fi
    fi
done

run_cut "offline-countries publish cuts every batch from the files and margins it was given" \
    "${publish_command[@]}" --only US,SI,AT
if expect_status 0 \
    && expect_contains "$output" "4 areas to publish, 0 already up" "the output" \
    && expect_contains "$output" "4 of 4 published" "the output"; then
    cut_calls="$(grep '^tool build ' <<< "$calls")"
    cut_missing=""
    for expected in "--planet $publish_build/planet.pmtiles" "--extras $publish_build/extras.pmtiles" "--margin-km 4" \
        "--trails $publish_build/trails.pmtiles" "--trails-margin-km 41.5" \
        "--trails-name $(plutil -extract trails.0.name raw -o - "$bundled_manifest")" \
        "--elevation $publish_build/elevation.pmtiles" "--elevation-margin-km 5" \
        "--elevation-name $(plutil -extract elevation.0.name raw -o - "$bundled_manifest")" \
        "--routing $publish_build/routing.pmtiles" "--routing-margin-km 7" \
        "--routing-name $(plutil -extract routing.0.name raw -o - "$bundled_manifest")" \
        "--places $publish_build/places.pmtiles" "--places-margin-km 16" \
        "--places-name $(plutil -extract places.0.name raw -o - "$bundled_manifest")"; do
        [[ "$(grep -cF -- " $expected " <<< "$cut_calls")" == 2 ]] || cut_missing+="$expected"$'\n'
    done
    if [[ -n "$cut_missing" ]]; then
        fail "the two batches were not both cut with these" "$cut_missing$cut_calls"
    elif expect_contains "$cut_calls" " --only AT,SI,US-CA " "the first batch" \
        && expect_contains "$cut_calls" " --only US-CO " "the second batch"; then
        pass
    fi
fi

run_cut "offline-countries publish takes the code of an area it has put up already" "${publish_command[@]}" --only US,SI
if expect_status 0 \
    && expect_contains "$output" "0 areas to publish, 4 already up" "the output" \
    && expect_absent "$calls" "tool build" "the calls"; then
    pass
fi
run_cut "offline-countries publish refuses a code no area goes by beside one it has put up already" \
    "${publish_command[@]}" --only SI,ZZ
if expect_status 1 \
    && expect_contains "$output" 'no area goes by "ZZ";' "the error" \
    && expect_absent "$output" "every area is up" "the output"; then
    pass
fi

# The next option is not a value: taken as one, `--out --batch` would cut into
# a directory of that name.
for command_option in publish:--batch publish:--only publish:--planet publish:--extras publish:--margin-km \
    publish:--trails publish:--trails-margin-km trails:--out trails:--only trails:--trails trails:--trails-margin-km; do
    option="${command_option#*:}"
    run_cut "offline-countries ${command_option%%:*} needs a value with $option" \
        "$offline_countries" "${command_option%%:*}" "$option" --batch
    if expect_status 2 && expect_contains "$output" "Missing value for $option" "the error"; then
        if [[ -z "$calls" ]]; then pass; else fail "called something first" "$calls"; fi
    fi
done

for role_margin in trails:50 elevation:5 routing:5 places:15; do
    role="${role_margin%%:*}"
    run_cut "offline-countries $role cuts the listed areas at its own margin unless told another" \
        "$offline_countries" "$role" "--$role" "$publish_build/$role.pmtiles" --only AT --out "$cut_work/$role"
    if expect_status 0 \
        && expect_contains "$calls" "tool $role " "the calls" \
        && expect_contains "$calls" " --$role $publish_build/$role.pmtiles " "the cut" \
        && expect_contains "$calls" " --$role-margin-km ${role_margin#*:} " "the cut" \
        && expect_contains "$calls" " --$role-name $(plutil -extract "$role.0.name" raw -o - "$bundled_manifest") " "the cut" \
        && expect_contains "$calls" " --only AT " "the cut" \
        && expect_contains "$calls" " --out $cut_work/$role " "the cut"; then
        run_cut "offline-countries $role takes a margin of its own" \
            "$offline_countries" "$role" "--$role" "$publish_build/$role.pmtiles" "--$role-margin-km" 8.5
        if expect_status 0 && expect_contains "$calls" " --$role-margin-km 8.5 " "the cut"; then
            pass
        fi
    fi
    run_cut "offline-countries $role refuses the map's options" \
        "$offline_countries" "$role" --planet "$publish_build/planet.pmtiles"
    if expect_status 2 && expect_absent "$calls" "tool" "the calls"; then
        pass
    fi
done
rm "$stub_bin/swiftc" "$stub_bin/shasum"

# Scripts/vector-archives.sh puts the manifest the app reads on the tile
# server, once every archive it names answers, and never one older than the
# server's. `curl` is a stub again, standing for both the tile server and R2:
# an archive's TileJSON answers 200 unless STUB_MISSING_ARCHIVES names it
# (410), the server's manifest is the file at STUB_SERVED_MANIFEST (a 404
# while there is none), and an upload with -T writes that file and answers
# 200, as `-w "%{http_code}"` prints them.
cat > "$stub_bin/curl" <<'STUB'
#!/usr/bin/env bash
printf 'curl %s\n' "$*" >> "$STUB_CALL_LOG"
out=/dev/null upload="" url=""
while (( $# )); do
    case "$1" in
        -o) out="$2"; shift 2 ;;
        -w|-H|--user|--aws-sigv4) shift 2 ;;
        -T) upload="$2"; shift 2 ;;
        -*) shift ;;
        *) url="$1"; shift ;;
    esac
done
if [[ -n "$upload" ]]; then
    cp "$upload" "$STUB_SERVED_MANIFEST"
    printf '200'
elif [[ "$url" == */manifest.json ]]; then
    if [[ -f "$STUB_SERVED_MANIFEST" ]]; then cp "$STUB_SERVED_MANIFEST" "$out"; printf '200'; else printf '404'; fi
elif [[ "$url" == *.json ]]; then
    name="$(basename "$url" .json)"
    if [[ " ${STUB_MISSING_ARCHIVES:-} " == *" $name "* ]]; then printf '410'; else printf '200'; fi
else
    echo "stub curl: no answer for '$url'" >&2
    exit 64
fi
STUB
chmod +x "$stub_bin/curl"
vector_archives="$repository_root/Scripts/vector-archives.sh"
archives_work="$work/vector-archives"
mkdir -p "$archives_work"
cp "$extras_work/r2.env" "$archives_work/r2.env"
cat > "$archives_work/manifest.json" <<'EOF'
{"version": 1, "revision": 2,
 "basemaps": [{"name": "planet-20261117", "schema": 4, "maximumZoom": 15}],
 "extras": [{"name": "extras-20261119", "generation": 2, "minimumZoom": 4}]}
EOF
export OPENHIKES_VECTOR_ARCHIVE_MANIFEST="$archives_work/manifest.json"
export OPENHIKES_TILE_SERVER="https://tiles.example.invalid"
export STUB_SERVED_MANIFEST="$archives_work/served.json"

OPENHIKES_R2_ENV="$archives_work/r2.env" STUB_MISSING_ARCHIVES="extras-20261119" \
    run_script "vector-archives publish refuses a manifest naming an archive the server does not have" \
    "$vector_archives" publish
if expect_status 1 \
    && expect_contains "$output" "answered 410 for extras-20261119" "the error" \
    && expect_absent "$calls" " -T " "the requests"; then
    pass
fi

OPENHIKES_R2_ENV="$archives_work/r2.env" \
    run_script "vector-archives publish puts the manifest in the bucket and reads it back through the server" \
    "$vector_archives" publish
if expect_status 0 \
    && expect_contains "$calls" "-H Content-Type: application/json -T $archives_work/manifest.json" "the upload" \
    && expect_contains "$calls" "stub-account.r2.cloudflarestorage.com/stub-bucket/manifest.json" "the upload" \
    && expect_contains "$output" "published revision 2 to https://tiles.example.invalid" "the output"; then
    pass
fi

OPENHIKES_R2_ENV="$archives_work/r2.env" \
    run_script "vector-archives publish leaves alone a manifest the server already has" \
    "$vector_archives" publish
if expect_status 0 \
    && expect_contains "$output" "already has revision 2" "the output" \
    && expect_absent "$calls" " -T " "the requests"; then
    pass
fi

# An app never moves to a lower revision than it has read, so a manifest that
# is not above the server's would reach none of them.
sed 's/"extras-20261119"/"extras-20261120"/' "$archives_work/manifest.json" > "$archives_work/next.json"
OPENHIKES_R2_ENV="$archives_work/r2.env" OPENHIKES_VECTOR_ARCHIVE_MANIFEST="$archives_work/next.json" \
    run_script "vector-archives publish refuses a revision no higher than the server's" \
    "$vector_archives" publish
if expect_status 1 \
    && expect_contains "$output" "revision 2 is not above 2" "the error" \
    && expect_absent "$calls" " -T " "the requests"; then
    pass
fi

sed 's/"planet-20261117"/"Planet-20261117"/' "$archives_work/manifest.json" > "$archives_work/unsafe.json"
OPENHIKES_VECTOR_ARCHIVE_MANIFEST="$archives_work/unsafe.json" \
    run_script "vector-archives check refuses a name the app would not read" \
    "$vector_archives" check
if expect_status 1 \
    && expect_contains "$output" "'Planet-20261117' is not a name the app reads" "the error"; then
    pass
fi
unset OPENHIKES_VECTOR_ARCHIVE_MANIFEST OPENHIKES_TILE_SERVER STUB_SERVED_MANIFEST

# The rest of the bucket's life: Scripts/vector-archives.sh copies Protomaps'
# build in, `use` names an archive in the manifest, and both scripts' `prune`
# delete what no manifest names. `curl` is a stub once more, standing for
# Protomaps, the tile server and R2 at once. The bucket is a directory,
# STUB_BUCKET, a file a key, listed, read, written and deleted as R2 would,
# multipart uploads included, whose ETag is S3's: the MD5 of the parts' MD5s
# and their count. A multipart upload sent `If-None-Match: *` is refused with a
# 412 when its key holds an object by the time it is completed, and
# STUB_LANDS_FIRST names a key another upload fills while one is under way.
# Protomaps is STUB_PROTOMAPS, its builds and their index,
# each build's ETag in a file beside it; the tile server serves the manifest
# at STUB_SERVED_MANIFEST, and an archive's TileJSON, at the zoom
# STUB_TILESET_ZOOM says (12), unless STUB_MISSING_ARCHIVES names it.
cat > "$stub_bin/curl" <<'STUB'
#!/usr/bin/env bash
printf 'curl %s\n' "$*" >> "$STUB_CALL_LOG"
out="" url="" method=GET upload="" dump="" code=false head=false fail=false if_none_match=false
while (( $# )); do
    case "$1" in
        -o) out="$2"; shift 2 ;;
        -D) dump="$2"; shift 2 ;;
        -X) method="$2"; shift 2 ;;
        -T) upload="$2"; method=PUT; shift 2 ;;
        -w) code=true; shift 2 ;;
        -H) [[ "$2" != "If-None-Match: *" ]] || if_none_match=true; shift 2 ;;
        --data-binary|-C|--user|--aws-sigv4) shift 2 ;;
        --*) shift ;;
        -*)
            [[ "$1" != *f* ]] || fail=true
            [[ "$1" != *I* ]] || { head=true; method=HEAD; }
            shift
            ;;
        *) url="$1"; shift ;;
    esac
done
status=200 headers="" body="$STUB_CALL_LOG.body"
: > "$body"
etag_of() {
    if [[ -f "$STUB_BUCKET.etags/$1" ]]; then cat "$STUB_BUCKET.etags/$1"; else md5 -q "$STUB_BUCKET/$1"; fi
}
bucket="https://stub-account.r2.cloudflarestorage.com/stub-bucket"
query=""
[[ "$url" != *\?* ]] || query="${url#*\?}"
path="${url%%\?*}"
case "$path" in
    "$bucket"|"$bucket/")
        prefix="$(sed -nE 's/.*prefix=([^&]*).*/\1/p' <<< "$query" | sed 's/%2F/\//g')"
        {
            printf '<ListBucketResult><IsTruncated>false</IsTruncated>'
            ( cd "$STUB_BUCKET" && find . -type f | sed 's|^\./||' | sort ) | while IFS= read -r key; do
                [[ "$key" == "$prefix"* ]] || continue
                [[ "$query" != *delimiter=* || "${key#"$prefix"}" != */* ]] || continue
                printf '<Contents><Key>%s</Key><LastModified>2026-11-19T00:00:00.000Z</LastModified>' "$key"
                printf '<Size>%s</Size></Contents>' "$(stat -f %z "$STUB_BUCKET/$key")"
            done
            printf '</ListBucketResult>'
        } > "$body"
        ;;
    "$bucket"/*)
        key="${path#"$bucket"/}"
        uploads="$STUB_BUCKET.uploads"
        case "$method:$query" in
            POST:uploads)
                mkdir -p "$uploads"
                [[ "$key" != "${STUB_LANDS_FIRST:-}" ]] || printf 'another' > "$STUB_BUCKET/$key"
                printf '<InitiateMultipartUploadResult><UploadId>stub+upload</UploadId></InitiateMultipartUploadResult>' > "$body"
                ;;
            PUT:uploadId=*partNumber=*)
                number="${query##*partNumber=}"
                cp "$upload" "$uploads/$number"
                headers="ETag: \"$(md5 -q "$upload")\"\r\n"
                ;;
            POST:uploadId=*)
                if $if_none_match && [[ -f "$STUB_BUCKET/$key" ]]; then
                    status=412
                    printf '<Error><Code>PreconditionFailed</Code></Error>' > "$body"
                else
                    mkdir -p "$(dirname "$STUB_BUCKET/$key")" "$(dirname "$STUB_BUCKET.etags/$key")"
                    parts="$(ls "$uploads" | sort -n)"
                    for part in $parts; do cat "$uploads/$part"; done > "$STUB_BUCKET/$key"
                    for part in $parts; do md5 -q "$uploads/$part"; done | tr -d '\n' | xxd -r -p | md5 -q \
                        | sed "s/\$/-$(wc -w <<< "$parts" | tr -d ' ')/" > "$STUB_BUCKET.etags/$key"
                    rm -rf "$uploads"
                fi
                ;;
            DELETE:uploadId=*) rm -rf "$uploads"; status=204 ;;
            DELETE:) rm -f "$STUB_BUCKET/$key" "$STUB_BUCKET.etags/$key"; status=204 ;;
            PUT:) mkdir -p "$(dirname "$STUB_BUCKET/$key")"; cp "$upload" "$STUB_BUCKET/$key" ;;
            GET:|HEAD:)
                if [[ -f "$STUB_BUCKET/$key" ]]; then
                    headers="Content-Length: $(stat -f %z "$STUB_BUCKET/$key")\r\nETag: \"$(etag_of "$key")\"\r\n"
                    [[ "$method" == HEAD ]] || cp "$STUB_BUCKET/$key" "$body"
                else
                    status=404
                fi
                ;;
            *) echo "stub curl: no answer for $method $url" >&2; exit 64 ;;
        esac
        ;;
    "$OPENHIKES_PROTOMAPS_INDEX") cp "$STUB_PROTOMAPS/builds.json" "$body" ;;
    "$OPENHIKES_PROTOMAPS_BUILDS"/*)
        file="$STUB_PROTOMAPS/$(basename "$path")"
        headers="Content-Length: $(stat -f %z "$file")\r\nETag: \"$(cat "$file.etag")\"\r\n"
        [[ "$method" == HEAD ]] || cp "$file" "$body"
        ;;
    "$OPENHIKES_TILE_SERVER"/manifest.json)
        if [[ -f "$STUB_SERVED_MANIFEST" ]]; then cp "$STUB_SERVED_MANIFEST" "$body"; else status=404; fi
        ;;
    "$OPENHIKES_TILE_SERVER"/*.json)
        [[ " ${STUB_MISSING_ARCHIVES:-} " != *" $(basename "$path" .json) "* ]] || status=410
        printf '{"minzoom":%s,"maxzoom":%s}' "${STUB_TILESET_ZOOM:-12}" "${STUB_TILESET_ZOOM:-12}" > "$body"
        ;;
    *) echo "stub curl: no answer for $method $url" >&2; exit 64 ;;
esac
(( status < 400 )) || ! $fail || exit 22
response="HTTP/1.1 $status\r\n$headers\r\n"
if $head; then
    printf '%b' "$response"
elif [[ "$dump" == - ]]; then
    printf '%b' "$response"
fi
if ! $head; then
    if [[ -n "$out" ]]; then cat "$body" > "$out"; else cat "$body"; fi
fi
! $code || printf '%s' "$status"
STUB
chmod +x "$stub_bin/curl"
bucket_work="$work/bucket"
export STUB_BUCKET="$bucket_work/bucket" STUB_PROTOMAPS="$bucket_work/protomaps"
export STUB_SERVED_MANIFEST="$bucket_work/served.json"
export OPENHIKES_VECTOR_ARCHIVE_MANIFEST="$bucket_work/manifest.json"
export OPENHIKES_TILE_SERVER="https://tiles.example.invalid"
export OPENHIKES_PROTOMAPS_BUILDS="https://protomaps.example.invalid"
export OPENHIKES_PROTOMAPS_INDEX="https://protomaps.example.invalid/builds.json"
export OPENHIKES_VECTOR_ARCHIVES_CACHE="$bucket_work/archives"
export OPENHIKES_R2_ENV="$extras_work/r2.env" OPENHIKES_R2_RETRY_SECONDS=0
mkdir -p "$STUB_BUCKET" "$STUB_PROTOMAPS"
cat > "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST" <<'EOF'
{
  "version": 1,
  "revision": 3,
  "basemaps": [
    { "name": "planet-20261117", "schema": 4, "maximumZoom": 15 },
    { "name": "planet-20261001", "schema": 3, "maximumZoom": 14 }
  ],
  "extras": [
    { "name": "extras-20261119", "generation": 2, "minimumZoom": 4 }
  ]
}
EOF
# Protomaps' index lists a build of a schema the app does not read after the
# one it does, and each build's ETag is what S3 gives a file sent in one part.
printf 'archive' > "$STUB_PROTOMAPS/20261118.pmtiles"
printf 'archive' > "$STUB_PROTOMAPS/20261117.pmtiles"
printf 'newer!!!!' > "$STUB_PROTOMAPS/20261119.pmtiles"
basemap_etag="$(md5 -q "$STUB_PROTOMAPS/20261118.pmtiles" | xxd -r -p | md5 -q)-1"
printf '%s' "$basemap_etag" > "$STUB_PROTOMAPS/20261118.pmtiles.etag"
printf '%s' "00000000000000000000000000000000-1" > "$STUB_PROTOMAPS/20261117.pmtiles.etag"
printf '%s' "$basemap_etag" > "$STUB_PROTOMAPS/20261119.pmtiles.etag"
# Two parts of 3 MiB and a byte could have been cut at 2 MiB or at 3.
head -c $(( 3 * 1024 * 1024 + 1 )) /dev/zero > "$STUB_PROTOMAPS/20261116.pmtiles"
printf '%s' "00000000000000000000000000000000-2" > "$STUB_PROTOMAPS/20261116.pmtiles.etag"
printf 'archive' > "$STUB_PROTOMAPS/20261115.pmtiles"
printf '%s' "$(md5 -q "$STUB_PROTOMAPS/20261115.pmtiles" | xxd -r -p | md5 -q)-1" \
    > "$STUB_PROTOMAPS/20261115.pmtiles.etag"
cat > "$STUB_PROTOMAPS/builds.json" <<EOF
[{"key": "20261114.pmtiles", "size": 7, "version": 4}, {"size": 7}, 7,
 {"key": "20261115.pmtiles", "size": 7, "version": "4.15.2"},
 {"key": "20261116.pmtiles", "size": $(( 3 * 1024 * 1024 + 1 )), "version": "4.15.2"},
 {"key": "20261117.pmtiles", "size": 7, "version": "4.15.2"},
 {"key": "20261118.pmtiles", "size": 7, "version": "4.15.2"},
 {"key": "20261119.pmtiles", "size": 9, "version": "5.0.0"}]
EOF

# One attempt is all the download is given, and the build arrives whole on
# it: a file is taken as whole after the transfer that finished it, the last
# one included.
OPENHIKES_DOWNLOAD_ATTEMPTS=1 \
    run_script "vector-archives basemap copies Protomaps' newest build of the app's schema in under Protomaps' own ETag" \
    "$vector_archives" basemap
if expect_status 0 \
    && expect_contains "$output" "Protomaps' 20261118 build, basemaps 4.15.2, 7 bytes" "the output" \
    && expect_contains "$output" "uploaded planet-20261118.pmtiles (7 bytes) as $basemap_etag" "the output" \
    && expect_contains "$calls" "?uploads" "the requests"; then
    if ! cmp -s "$STUB_BUCKET/planet-20261118.pmtiles" "$STUB_PROTOMAPS/20261118.pmtiles"; then
        fail "the bucket does not hold Protomaps' bytes"
    elif ! cmp -s "$OPENHIKES_VECTOR_ARCHIVES_CACHE/planet-20261118.pmtiles" "$STUB_PROTOMAPS/20261118.pmtiles"; then
        fail "no whole local copy was kept for the countries"
    else
        pass
    fi
fi

rm -rf "$OPENHIKES_VECTOR_ARCHIVES_CACHE"
run_script "vector-archives basemap leaves alone a build the bucket holds under Protomaps' ETag, and downloads nothing" \
    "$vector_archives" basemap
if expect_status 0 \
    && expect_contains "$output" "already has planet-20261118 as $basemap_etag" "the output" \
    && expect_absent "$calls" "-C -" "the requests" \
    && expect_absent "$calls" "?uploads" "the requests"; then
    pass
fi

# A copy that does not come to the source's ETag is abandoned before it is
# completed, so the bucket never holds it under the name the manifest would
# give it.
# Parts sent side by side share the cap: eight parts at 16 MiB a second
# are 2 MiB a second each. A part is given up only once it stalls, never at a
# deadline, which a part held to its share of a low cap would never meet.
OPENHIKES_R2_MIB_PER_SECOND=16 \
    run_script "vector-archives basemap abandons a copy that does not come to Protomaps' ETag" \
    "$vector_archives" basemap 20261117
if expect_status 1 \
    && expect_contains "$calls" "--limit-rate 2097152 -o /dev/null -D - --speed-limit 1024 --speed-time 60 -T" \
        "a part's upload" \
    && expect_absent "$calls" "--max-time" "a part's upload" \
    && expect_contains "$output" "not 00000000000000000000000000000000-1; nothing was written" "the error" \
    && expect_contains "$calls" "-X DELETE https://stub-account.r2.cloudflarestorage.com/stub-bucket/planet-20261117.pmtiles?uploadId=stub%2Bupload" \
        "the requests"; then
    if [[ -f "$STUB_BUCKET/planet-20261117.pmtiles" ]]; then
        fail "the bucket holds the copy"
    else
        pass
    fi
fi

run_script "vector-archives basemap refuses a build whose parts could have been cut at more than one size" \
    "$vector_archives" basemap 20261116
if expect_status 1 \
    && expect_contains "$output" "parts could each be 2 to 3 MiB" "the error" \
    && expect_absent "$calls" "-C -" "the requests" \
    && expect_absent "$calls" "?uploads" "the requests"; then
    pass
fi

# The bucket already holds that day's name with other bytes, which would
# refuse the copy only once it was downloaded.
printf 'others' > "$STUB_BUCKET/planet-20261115.pmtiles"
run_script "vector-archives basemap refuses a name the bucket holds other bytes under, before downloading" \
    "$vector_archives" basemap 20261115
if expect_status 1 \
    && expect_contains "$output" "already has planet-20261115 as $(md5 -q "$STUB_BUCKET/planet-20261115.pmtiles")" \
        "the error" \
    && expect_absent "$calls" "-C -" "the requests" \
    && expect_absent "$calls" "?uploads" "the requests"; then
    pass
fi
rm "$STUB_BUCKET/planet-20261115.pmtiles"

cp "$STUB_PROTOMAPS/builds.json" "$bucket_work/builds.json"
for builds in '{"error": "unavailable"}' '[{"key": "20261118.pm' "" \
    '{"latest": {"key": "20261118.pmtiles", "size": 7, "version": "4.15.2"}}'; do
    printf '%s' "$builds" > "$STUB_PROTOMAPS/builds.json"
    run_script "vector-archives basemap refuses an index that lists no builds ($builds)" "$vector_archives" basemap
    if expect_status 1 \
        && expect_contains "$output" "$OPENHIKES_PROTOMAPS_INDEX is not a list of builds" "the error" \
        && expect_absent "$calls" "curl -sI" "the requests"; then
        pass
    fi
done
cp "$bucket_work/builds.json" "$STUB_PROTOMAPS/builds.json"

run_script "vector-archives basemap refuses a day Protomaps built in a schema the app does not read" \
    "$vector_archives" basemap 20261119
if expect_status 1 \
    && expect_contains "$output" "Protomaps built 20261119 with basemaps 5.0.0, and the app reads schema 4" "the error"; then
    pass
fi

# Scripts/vector-extras.sh uploads the extras in parts too, into a bucket of
# their own here, under a name the tile server's cache keeps for a day. It
# asks whether the name is free, then completes the upload on condition that
# it still is, and only that condition stops a second upload that also found
# the name free from replacing the first: without it, an upload made alone
# goes exactly as it does with it.
extras_bucket="$bucket_work/extras-bucket"
mkdir -p "$extras_bucket"
extras_archive="$extras_work/extras-20261120-00.pmtiles"
printf 'archive' > "$extras_archive"
STUB_BUCKET="$extras_bucket" \
    run_script "vector-extras upload sends the extras in parts, completed on condition that the name is still free" \
    "$vector_extras" upload "$extras_archive"
if expect_status 0 \
    && expect_contains "$calls" "?uploads" "the requests" \
    && expect_contains "$calls" "-X POST -H If-None-Match: * -H Content-Type: application/xml" "the completion" \
    && expect_contains "$output" "uploaded extras-20261120-00.pmtiles (7 bytes) as" "the output" \
    && expect_contains "$output" "next, Scripts/vector-archives.sh use extras-20261120-00" "the output"; then
    if cmp -s "$extras_bucket/extras-20261120-00.pmtiles" "$extras_archive"; then
        pass
    else
        fail "the bucket does not hold the extras"
    fi
fi

STUB_BUCKET="$extras_bucket" \
    run_script "vector-extras upload refuses a name already in the bucket, before sending anything" \
    "$vector_extras" upload "$extras_archive"
if expect_status 1 \
    && expect_contains "$output" "extras-20261120-00.pmtiles is already in stub-bucket; build from a newer planet" \
        "the error" \
    && expect_absent "$calls" "?uploads" "the requests"; then
    pass
fi

extras_archive="$extras_work/extras-20261120-01.pmtiles"
printf 'archive' > "$extras_archive"
STUB_BUCKET="$extras_bucket" STUB_LANDS_FIRST=extras-20261120-01.pmtiles \
    run_script "vector-extras upload refuses a name another upload took after it was found free" \
    "$vector_extras" upload "$extras_archive"
if expect_status 1 \
    && expect_contains "$output" "extras-20261120-01.pmtiles reached stub-bucket from another upload first" "the error" \
    && expect_contains "$calls" \
        "-X DELETE https://stub-account.r2.cloudflarestorage.com/stub-bucket/extras-20261120-01.pmtiles?uploadId=stub%2Bupload" \
        "the requests"; then
    if [[ "$(cat "$extras_bucket/extras-20261120-01.pmtiles")" == another ]]; then
        pass
    else
        fail "the upload was written over the one that landed first"
    fi
fi

# Scripts/trail-cells.sh's upload-archive puts the trail maker's archive in the
# bucket as the extras go, under the name the build gave it, and on the same
# condition that the name is still free.
routing_bucket="$bucket_work/routing-bucket"
mkdir -p "$routing_bucket"
STUB_BUCKET="$routing_bucket" \
    run_script "trail-cells upload-archive sends the trail maker's archive in parts under its own name" \
    "$trail_cells" upload-archive "$routing_out"
if expect_status 0 \
    && expect_contains "$calls" "stub-bucket/routing-20261122-00.pmtiles?uploads" "the requests" \
    && expect_contains "$calls" "-X POST -H If-None-Match: * -H Content-Type: application/xml" "the completion" \
    && expect_contains "$output" "uploaded routing-20261122-00.pmtiles" "the output" \
    && expect_contains "$output" "Next, Scripts/vector-archives.sh use routing-20261122-00, then publish." "the output"; then
    if cmp -s "$routing_bucket/routing-20261122-00.pmtiles" "$routing_out/routing-20261122-00.pmtiles"; then
        pass
    else
        fail "the bucket does not hold the archive"
    fi
fi

STUB_BUCKET="$routing_bucket" \
    run_script "trail-cells upload-archive refuses a routing name already in the bucket, before sending anything" \
    "$trail_cells" upload-archive "$routing_out"
if expect_status 1 \
    && expect_contains "$output" "routing-20261122-00.pmtiles is already in stub-bucket" "the error" \
    && expect_absent "$calls" "?uploads" "the requests"; then
    pass
fi

# A pack goes up as the trail maker's archive does, under the name the pack
# gave it and on the same condition.
STUB_BUCKET="$routing_bucket" \
    run_script "trail-cells upload-archive sends a pack in parts under its own name" \
    "$trail_cells" upload-archive "$cells_squares.archive"
if expect_status 0 \
    && expect_contains "$calls" "stub-bucket/trails-20261112-21.pmtiles?uploads" "the requests" \
    && expect_contains "$output" "uploaded trails-20261112-21.pmtiles" "the output" \
    && expect_contains "$output" "Next, Scripts/vector-archives.sh use trails-20261112-21, then publish." "the output"; then
    if cmp -s "$routing_bucket/trails-20261112-21.pmtiles" "$cells_squares.archive/trails-20261112-21.pmtiles"; then
        pass
    else
        fail "the bucket does not hold the archive"
    fi
fi

STUB_BUCKET="$routing_bucket" \
    run_script "trail-cells upload-archive refuses a name already in the bucket, before sending anything" \
    "$trail_cells" upload-archive "$cells_squares.archive"
if expect_status 1 \
    && expect_contains "$output" "trails-20261112-21.pmtiles is already in stub-bucket" "the error" \
    && expect_absent "$calls" "?uploads" "the requests"; then
    pass
fi

STUB_BUCKET="$routing_bucket" \
    run_script "trail-cells upload-archive refuses a directory that is no archive's, before sending anything" \
    "$trail_cells" upload-archive "$cells_squares"
if expect_status 1 \
    && expect_contains "$output" "holds no archive-build.json" "the error" \
    && expect_contains "$output" "If it holds a routing-build.json, an earlier build-routing wrote that: rename it" \
        "the error" \
    && expect_absent "$calls" "curl" "the requests"; then
    pass
fi

cells_partial_pack="$bucket_work/partial-pack"
mkdir -p "$cells_partial_pack"
cp "$routes_squares.archive/routes-20261112-21.pmtiles" "$cells_partial_pack/"
sed 's/"complete" : true/"complete" : false/' "$routes_squares.archive/archive-build.json" \
    > "$cells_partial_pack/archive-build.json"
STUB_BUCKET="$routing_bucket" \
    run_script "trail-cells upload-archive refuses an archive that is not the whole world, before sending anything" \
    "$trail_cells" upload-archive "$cells_partial_pack"
if expect_status 1 \
    && expect_contains "$output" "routes-20261112-21 is not the whole world" "the error" \
    && expect_absent "$calls" "curl" "the requests"; then
    pass
fi

# `use` puts the new basemap first, drops the one of its schema behind it,
# which no build would draw from any more, and keeps the first of another
# schema for the builds that read only that. The server has this manifest's
# revision, so the new one is one above it.
cp "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST" "$STUB_SERVED_MANIFEST"
run_script "vector-archives use heads the basemaps with an archive and keeps only another schema's behind it" \
    "$vector_archives" use planet-20261118
if expect_status 0 \
    && expect_contains "$output" "planet-20261118 heads the basemaps at revision 4" "the output"; then
    expected_basemaps="$(printf '%s\n' \
        '    { "name": "planet-20261118", "schema": 4, "maximumZoom": 15 },' \
        '    { "name": "planet-20261001", "schema": 3, "maximumZoom": 14 }')"
    manifest_now="$(cat "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST")"
    if expect_contains "$manifest_now" "\"revision\": 4," "the manifest" \
        && expect_contains "$manifest_now" "$expected_basemaps" "the manifest" \
        && expect_contains "$manifest_now" '"name": "extras-20261119", "generation": 2, "minimumZoom": 4' "the manifest" \
        && expect_absent "$manifest_now" "planet-20261117" "the manifest"; then
        pass
    fi
fi

# A second archive named before the manifest is published goes out in the
# same revision: apps only ever see the published ones.
run_script "vector-archives use raises the revision once for every archive named before a publish" \
    "$vector_archives" use extras-20261120
if expect_status 0 \
    && expect_contains "$output" "extras-20261120 heads the extras at revision 4" "the output" \
    && expect_absent "$(cat "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST")" "extras-20261119" "the manifest"; then
    pass
fi

# Naming an archive the list already has, as a step back would, keeps its
# own schema and zoom: given the head's, it would be drawn by builds of a
# schema it is not, in place of the one they read.
run_script "vector-archives use keeps the schema of an archive the list already has" \
    "$vector_archives" use planet-20261001
if expect_status 0 \
    && expect_contains "$output" "planet-20261001 heads the basemaps at revision 4" "the output"; then
    expected_basemaps="$(printf '%s\n' \
        '    { "name": "planet-20261001", "schema": 3, "maximumZoom": 14 },' \
        '    { "name": "planet-20261118", "schema": 4, "maximumZoom": 15 }')"
    if expect_contains "$(cat "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST")" "$expected_basemaps" "the manifest"; then
        pass
    fi
fi

# An archive already first still drops one of its generation behind it,
# which every build passes over for it: the manifest of an extras build kept
# listed while the countries were cut from it.
cat > "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST" <<'EOF'
{
  "version": 1,
  "revision": 4,
  "basemaps": [
    { "name": "planet-20261118", "schema": 4, "maximumZoom": 15 },
    { "name": "planet-20261001", "schema": 3, "maximumZoom": 14 }
  ],
  "extras": [
    { "name": "extras-20261120", "generation": 2, "minimumZoom": 4 },
    { "name": "extras-20261119", "generation": 2, "minimumZoom": 4 }
  ]
}
EOF
run_script "vector-archives use drops what no build draws behind an archive already first" \
    "$vector_archives" use extras-20261120
if expect_status 0 \
    && expect_contains "$output" "extras-20261120 heads the extras at revision 4" "the output" \
    && expect_absent "$(cat "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST")" "extras-20261119" "the manifest"; then
    pass
fi

run_script "vector-archives use leaves a manifest alone where the archive is first and nothing is behind it" \
    "$vector_archives" use extras-20261120
if expect_status 0 \
    && expect_contains "$output" "extras-20261120 is already the manifest's first of its extras" "the output"; then
    pass
fi

STUB_MISSING_ARCHIVES="extras-20261121" \
    run_script "vector-archives use refuses an archive the tile server does not serve" \
    "$vector_archives" use extras-20261121
if expect_status 1 \
    && expect_contains "$output" "does not serve extras-20261121; upload it first" "the error" \
    && expect_absent "$(cat "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST")" "extras-20261121" "the manifest"; then
    pass
fi

# Another checkout has since published newer extras as revision 5. Naming a
# basemap here would keep this checkout's extras and publish them over the
# server's, so `use` refuses until the checkout has the server's manifest.
sed -e 's/"revision": 4/"revision": 5/' -e 's/"extras-20261120"/"extras-20261121"/' \
    "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST" > "$STUB_SERVED_MANIFEST"
cp "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST" "$bucket_work/before.json"
run_script "vector-archives use refuses a manifest behind the server's" \
    "$vector_archives" use planet-20261119
if expect_status 1 \
    && expect_contains "$output" "has revision 5, and $OPENHIKES_VECTOR_ARCHIVE_MANIFEST is revision 4" "the error"; then
    if cmp -s "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST" "$bucket_work/before.json"; then
        pass
    else
        fail "the manifest was edited" "$(cat "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST")"
    fi
fi
cp "$bucket_work/before.json" "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST"

# The trail maker's archive has a list of its own, `routing`, which a manifest
# from before it does not have. The first archive names its generation, takes
# the zoom the server reads out of it, and leaves the basemaps and the extras
# as they were; a later one of the same generation takes its place.
cp "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST" "$STUB_SERVED_MANIFEST"
run_script "vector-archives use refuses a first routing archive that names no generation" \
    "$vector_archives" use routing-20261122-00
if expect_status 1 \
    && expect_contains "$output" "has no routing to take the generation from" "the error"; then
    if cmp -s "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST" "$bucket_work/before.json"; then
        pass
    else
        fail "the manifest was edited" "$(cat "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST")"
    fi
fi

run_script "vector-archives use starts the routing list at the generation it is given and the zoom the server reads" \
    "$vector_archives" use routing-20261122-00 --generation 1
if expect_status 0 \
    && expect_contains "$output" "routing-20261122-00 heads the routing at revision 5" "the output"; then
    manifest_now="$(cat "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST")"
    expected_routing="$(printf '%s\n' '  "routing": [' \
        '    { "name": "routing-20261122-00", "generation": 1, "zoom": 12 }' '  ]')"
    if expect_contains "$manifest_now" "$expected_routing" "the manifest" \
        && expect_contains "$manifest_now" '"name": "planet-20261118", "schema": 4, "maximumZoom": 15' "the manifest" \
        && expect_contains "$manifest_now" '"name": "extras-20261120", "generation": 2, "minimumZoom": 4' "the manifest"; then
        pass
    fi
fi

run_script "vector-archives use keeps the routing list when it heads the basemaps" \
    "$vector_archives" use planet-20261001
if expect_status 0 \
    && expect_contains "$(cat "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST")" \
        '{ "name": "routing-20261122-00", "generation": 1, "zoom": 12 }' "the manifest"; then
    pass
fi

run_script "vector-archives use puts a later routing archive in the place of one of its generation" \
    "$vector_archives" use routing-20261129-00
if expect_status 0 \
    && expect_contains "$output" "routing-20261129-00 heads the routing at revision 5" "the output" \
    && expect_contains "$(cat "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST")" \
        '{ "name": "routing-20261129-00", "generation": 1, "zoom": 12 }' "the manifest" \
    && expect_absent "$(cat "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST")" "routing-20261122-00" "the manifest"; then
    pass
fi

# The day hikes', the hiking-routes layer's and the places' archives have a
# list each after `routing`, which a manifest from before them does not have,
# on the routing list's terms: the first names its generation, and each is
# listed at the deepest zoom the server says its tiles are at. The lists go
# in one order whichever is named first.
cp "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST" "$bucket_work/before-squares.json"
run_script "vector-archives use refuses a first trails archive that names no generation" \
    "$vector_archives" use trails-20261122-00
if expect_status 1 && expect_contains "$output" "has no trails to take the generation from" "the error"; then
    if cmp -s "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST" "$bucket_work/before-squares.json"; then
        pass
    else
        fail "the manifest was edited" "$(cat "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST")"
    fi
fi

STUB_TILESET_ZOOM=11 \
    run_script "vector-archives use starts the trails list after the routing list, at the zoom the server reads" \
    "$vector_archives" use trails-20261122-00 --generation 1
if expect_status 0 && expect_contains "$output" "trails-20261122-00 heads the trails at revision 5" "the output"; then
    expected_squares="$(printf '%s\n' '  "routing": [' \
        '    { "name": "routing-20261129-00", "generation": 1, "zoom": 12 }' '  ],' '  "trails": [' \
        '    { "name": "trails-20261122-00", "generation": 1, "zoom": 11 }' '  ]' '}')"
    if expect_contains "$(cat "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST")" "$expected_squares" "the manifest"; then
        pass
    fi
fi

STUB_TILESET_ZOOM=9 run_script "vector-archives use starts the places list after the trails list" \
    "$vector_archives" use places-20261122-00 --generation 1
STUB_TILESET_ZOOM=11 run_script "vector-archives use puts the routes list between the trails and the places" \
    "$vector_archives" use routes-20261122-00 --generation 1
if expect_status 0 && expect_contains "$output" "routes-20261122-00 heads the routes at revision 5" "the output"; then
    expected_squares="$(printf '%s\n' '  "trails": [' \
        '    { "name": "trails-20261122-00", "generation": 1, "zoom": 11 }' '  ],' '  "routes": [' \
        '    { "name": "routes-20261122-00", "generation": 1, "zoom": 11 }' '  ],' '  "places": [' \
        '    { "name": "places-20261122-00", "generation": 1, "zoom": 9 }' '  ]' '}')"
    if expect_contains "$(cat "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST")" "$expected_squares" "the manifest"; then
        pass
    fi
fi

STUB_TILESET_ZOOM=11 run_script "vector-archives use puts a later trails archive in the place of one of its generation" \
    "$vector_archives" use trails-20261129-00
if expect_status 0 \
    && expect_contains "$(cat "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST")" \
        '{ "name": "trails-20261129-00", "generation": 1, "zoom": 11 }' "the manifest" \
    && expect_absent "$(cat "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST")" "trails-20261122-00" "the manifest" \
    && expect_contains "$(cat "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST")" "routes-20261122-00" "the manifest"; then
    pass
fi

# A manifest with none of the lists of squares is written as it was before
# there were any, byte for byte.
cat > "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST" <<'EOF'
{
  "version": 1,
  "revision": 6,
  "basemaps": [
    { "name": "planet-20261118", "schema": 4, "maximumZoom": 15 }
  ],
  "extras": [
    { "name": "extras-20261120", "generation": 2, "minimumZoom": 4 }
  ]
}
EOF
cp "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST" "$STUB_SERVED_MANIFEST"
run_script "vector-archives use writes a manifest with no lists of squares as it was before there were any" \
    "$vector_archives" use extras-20261121
expected_manifest="$(printf '%s\n' '{' '  "version": 1,' '  "revision": 7,' '  "basemaps": [' \
    '    { "name": "planet-20261118", "schema": 4, "maximumZoom": 15 }' '  ],' '  "extras": [' \
    '    { "name": "extras-20261121", "generation": 2, "minimumZoom": 4 }' '  ]' '}')"
if expect_status 0; then
    if [[ "$(cat "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST")" == "$expected_manifest" ]]; then
        pass
    else
        fail "the manifest is not the one written before there were lists of squares" \
            "$(cat "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST")"
    fi
fi

# `publish` holds the file to the server's copy byte for byte, so the manifest
# the app bundles comes back as it is laid out when `use` puts the head of any
# of its lists back.
bundled_manifest="$repository_root/OpenHikes/Tiles/Vector/VectorTileArchiveManifest.json"
bundled_revision="$(jq .revision "$bundled_manifest")"
for list in $(jq -r 'to_entries[] | select(.value | type == "array").key' "$bundled_manifest"); do
    head_archive="$(jq -r --arg list "$list" '.[$list][0].name' "$bundled_manifest")"
    sed -e "s/\"revision\": $bundled_revision,/\"revision\": $(( bundled_revision - 1 )),/" \
        -e "s/\"$head_archive\"/\"${head_archive%%-*}-20200101\"/" "$bundled_manifest" > "$STUB_SERVED_MANIFEST"
    cp "$STUB_SERVED_MANIFEST" "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST"
    STUB_TILESET_ZOOM="$(jq --arg list "$list" '.[$list][0].zoom // 0' "$bundled_manifest")" \
        run_script "vector-archives use writes the bundled manifest as it stands, with the head of its $list put back" \
        "$vector_archives" use "$head_archive"
    if expect_status 0; then
        if cmp -s "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST" "$bundled_manifest"; then pass
        else fail "the manifest differs from the bundled one" "$(cat "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST")"; fi
    fi
done

# A manifest with a hole in it, in whichever list, is refused rather than
# written again around it: no app would read what came out.
for hole in basemaps.schema extras.generation trails.zoom; do
    jq --arg list "${hole%.*}" --arg field "${hole#*.}" 'del(.[$list][0][$field])' "$bundled_manifest" \
        > "$STUB_SERVED_MANIFEST"
    cp "$STUB_SERVED_MANIFEST" "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST"
    run_script "vector-archives use refuses a manifest whose ${hole%.*} have no ${hole#*.}" \
        "$vector_archives" use planet-20270101 --schema 4
    if expect_status 1 \
        && expect_contains "$output" "${hole%.*} 0 in $OPENHIKES_VECTOR_ARCHIVE_MANIFEST has no ${hole#*.}" "the error"; then
        if cmp -s "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST" "$STUB_SERVED_MANIFEST"; then pass
        else fail "the manifest was edited" "$(cat "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST")"; fi
    fi
done

cp "$bundled_manifest" "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST"
jq 'del(.revision)' "$bundled_manifest" > "$STUB_SERVED_MANIFEST"
run_script "vector-archives use refuses a server's manifest that has no revision" \
    "$vector_archives" use planet-20270101
if expect_status 1 \
    && expect_contains "$output" "the manifest on https://tiles.example.invalid has no revision" "the error"; then
    if cmp -s "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST" "$bundled_manifest"; then pass
    else fail "the manifest was edited" "$(cat "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST")"; fi
fi

# Every manifest has its extras, though, if only as an empty list.
jq '.routes = [] | .extras = []' "$bundled_manifest" > "$STUB_SERVED_MANIFEST"
cp "$STUB_SERVED_MANIFEST" "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST"
run_script "vector-archives use leaves out a list of squares that has no archive" \
    "$vector_archives" use planet-20270101
if expect_status 0 \
    && expect_absent "$(cat "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST")" '"routes"' "the manifest" \
    && expect_contains "$(cat "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST")" '"extras": [' "the manifest"; then
    pass
fi

# prune reads a kind off the start of a name, so the hiking routes' archives
# are a kind of their own beside the routing graph's: each loses only one
# earlier than its own the server names, and a set the server names none of
# keeps everything.
cat > "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST" <<'EOF'
{
  "version": 1,
  "revision": 8,
  "basemaps": [
    { "name": "planet-20261118", "schema": 4, "maximumZoom": 15 }
  ],
  "extras": [
    { "name": "extras-20261120", "generation": 2, "minimumZoom": 4 }
  ],
  "routing": [
    { "name": "routing-20261129-00", "generation": 1, "zoom": 12 }
  ],
  "routes": [
    { "name": "routes-20261122-00", "generation": 1, "zoom": 11 }
  ]
}
EOF
cp "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST" "$STUB_SERVED_MANIFEST"
squares_prune_bucket="$bucket_work/squares-prune-bucket"
mkdir -p "$squares_prune_bucket"
for key in planet-20261118.pmtiles extras-20261120.pmtiles routing-20261115-00.pmtiles routing-20261129-00.pmtiles \
    routes-20261115-00.pmtiles routes-20261122-00.pmtiles trails-20261206-00.pmtiles manifest.json; do
    printf 'bytes' > "$squares_prune_bucket/$key"
done
STUB_BUCKET="$squares_prune_bucket" \
    run_script "vector-archives prune tells the hiking routes' archives from the routing graph's" \
    "$vector_archives" prune
if expect_status 0 \
    && expect_contains "$output" "deleted routing-20261115-00.pmtiles" "the output" \
    && expect_contains "$output" "deleted routes-20261115-00.pmtiles" "the output" \
    && expect_contains "$output" "kept trails-20261206-00.pmtiles (5 bytes): the server names no later archive of its kind" \
        "the output"; then
    remaining="$(cd "$squares_prune_bucket" && find . -type f | sed 's|^\./||' | LC_ALL=C sort | tr '\n' ' ')"
    if [[ "$remaining" != "extras-20261120.pmtiles manifest.json planet-20261118.pmtiles routes-20261122-00.pmtiles routing-20261129-00.pmtiles trails-20261206-00.pmtiles " ]]; then
        fail "the bucket holds the wrong archives afterwards" "$remaining"
    else
        pass
    fi
fi
cp "$bucket_work/before-squares.json" "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST"

# prune treats the routing archives as a kind of their own: an earlier one
# than the server names goes, and a later one is an upload not yet named.
cp "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST" "$STUB_SERVED_MANIFEST"
routing_prune_bucket="$bucket_work/routing-prune-bucket"
mkdir -p "$routing_prune_bucket"
for key in planet-20261001.pmtiles planet-20261118.pmtiles extras-20261120.pmtiles routing-20261115-00.pmtiles \
    routing-20261129-00.pmtiles routing-20261206-00.pmtiles manifest.json; do
    printf 'bytes' > "$routing_prune_bucket/$key"
done
STUB_BUCKET="$routing_prune_bucket" \
    run_script "vector-archives prune deletes a routing archive the server has moved past, and keeps a later one" \
    "$vector_archives" prune
if expect_status 0 \
    && expect_contains "$output" "deleted routing-20261115-00.pmtiles" "the output" \
    && expect_contains "$output" "kept routing-20261206-00.pmtiles (5 bytes): the server names no later archive of its kind" \
        "the output"; then
    if [[ -f "$routing_prune_bucket/routing-20261129-00.pmtiles" ]]; then
        pass
    else
        fail "the routing archive the server names was deleted"
    fi
fi
cp "$bucket_work/before.json" "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST"

# The bucket holds the archives both manifests name, one only this manifest
# names (uploaded, not yet published), one neither names, the manifest and a
# country, of which prune deletes the one neither names alone.
sed 's/"extras-20261120"/"extras-20261119"/' "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST" > "$STUB_SERVED_MANIFEST"
mkdir -p "$STUB_BUCKET/countries"
# A later basemap neither manifest names yet is an upload on its way to a
# `use`, perhaps in another checkout, and is kept with it.
for key in planet-20261001.pmtiles planet-20261117.pmtiles planet-20261125.pmtiles extras-20261118.pmtiles \
    extras-20261119.pmtiles extras-20261120.pmtiles manifest.json countries/SI-20261117.pmtiles; do
    printf 'bytes' > "$STUB_BUCKET/$key"
done
run_script "vector-archives prune --dry-run deletes nothing" "$vector_archives" prune --dry-run
if expect_status 0 \
    && expect_contains "$output" "would delete planet-20261117.pmtiles (5 bytes)" "the output" \
    && expect_absent "$calls" "-X DELETE" "the requests"; then
    pass
fi

run_script "vector-archives prune deletes the archives the server has moved past that neither manifest names" \
    "$vector_archives" prune
if expect_status 0 \
    && expect_contains "$output" "deleted planet-20261117.pmtiles" "the output" \
    && expect_contains "$output" "deleted extras-20261118.pmtiles" "the output" \
    && expect_contains "$output" "kept planet-20261125.pmtiles (5 bytes): the server names no later archive of its kind" \
        "the output"; then
    remaining="$(cd "$STUB_BUCKET" && find . -type f | sed 's|^\./||' | LC_ALL=C sort | tr '\n' ' ')"
    kept="countries/SI-20261117.pmtiles extras-20261119.pmtiles extras-20261120.pmtiles manifest.json"
    if [[ "$remaining" != "$kept planet-20261001.pmtiles planet-20261118.pmtiles planet-20261125.pmtiles " ]]; then
        fail "the bucket holds the wrong archives afterwards" "$remaining"
    else
        pass
    fi
fi

rm "$STUB_BUCKET/planet-20261118.pmtiles"
run_script "vector-archives prune deletes nothing while the server's manifest names an archive the bucket lacks" \
    "$vector_archives" prune
if expect_status 1 \
    && expect_contains "$output" "names planet-20261118, which stub-bucket does not hold" "the error" \
    && expect_absent "$calls" "-X DELETE" "the requests"; then
    pass
fi

# Each manifest names extras the other does not, and one of the two is not a
# whole manifest. Read as naming nothing, or no extras, it would have prune
# delete the extras the apps, or the checkout's next publish, draw from.
printf 'bytes' > "$STUB_BUCKET/planet-20261118.pmtiles"
printf 'bytes' > "$STUB_BUCKET/extras-20261121.pmtiles"
cp "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST" "$bucket_work/checkout.json"
sed 's/"extras-20261120"/"extras-20261121"/' "$bucket_work/checkout.json" > "$bucket_work/server.json"
for whose in server checkout; do
    for broken in "cut short" empty "written twice" "of revision 04" "of a later version" "without a revision" \
        "without a basemap" "without its extras" "with extras of no generation" "with extras that are no list" \
        "with extras that have no name" "with routes that are no list"; do
        cp "$bucket_work/server.json" "$STUB_SERVED_MANIFEST"
        cp "$bucket_work/checkout.json" "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST"
        if [[ "$whose" == server ]]; then
            file="$STUB_SERVED_MANIFEST" what="the manifest on https://tiles.example.invalid"
        else
            file="$OPENHIKES_VECTOR_ARCHIVE_MANIFEST" what="$OPENHIKES_VECTOR_ARCHIVE_MANIFEST"
        fi
        reason="$what is not a version 1 manifest"
        whole="$(cat "$file")"
        case "$broken" in
            "cut short") head -c 60 <<< "$whole" > "$file" ;;
            empty) : > "$file" ;;
            "written twice") printf '%s\n%s\n' "$whole" "$whole" > "$file" ;;
            "of revision 04") sed 's/"revision": /"revision": 0/' <<< "$whole" > "$file" ;;
            "of a later version") jq '.version = 2' <<< "$whole" > "$file" ;;
            "without a revision") jq 'del(.revision)' <<< "$whole" > "$file"; reason="$what has no revision" ;;
            "without a basemap") jq '.basemaps = []' <<< "$whole" > "$file"; reason="$what names no basemap" ;;
            "without its extras") jq 'del(.extras)' <<< "$whole" > "$file"; reason="$what has no extras" ;;
            "with extras of no generation")
                jq 'del(.extras[0].generation)' <<< "$whole" > "$file"; reason="extras 0 in $what has no generation" ;;
            "with extras that are no list") jq '.extras = 0' <<< "$whole" > "$file"; reason="$what has no extras" ;;
            "with extras that have no name")
                jq 'del(.extras[0].name)' <<< "$whole" > "$file"; reason="extras 0 in $what has no name" ;;
            "with routes that are no list") jq '.routes = "none"' <<< "$whole" > "$file"; reason="$what has no routes" ;;
        esac
        run_script "vector-archives prune deletes nothing when the $whose's manifest is $broken" "$vector_archives" prune
        if expect_status 1 \
            && expect_contains "$output" "$reason" "the error" \
            && expect_contains "$output" "prune nothing without it" "the error" \
            && expect_absent "$calls" "-X DELETE" "the requests"; then
            pass
        fi
    done
done
cp "$bucket_work/checkout.json" "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST"
rm -f "$STUB_BUCKET/planet-20261118.pmtiles" "$STUB_BUCKET/extras-20261121.pmtiles"

# Scripts/offline-countries.sh prune deletes the countries' archives of a
# build earlier than the one the server's manifest lists for their area, a
# region's and a detail file's included, and only those. An upload puts its
# files up before the manifest that lists them, so a later build's file the
# manifest does not list yet, and an area it does not list at all, are kept.
cat > "$STUB_BUCKET/countries/manifest.json" <<EOF
{"version": 1, "countries": [
 {"id": "SI", "build": "20261118", "schema": 4, "names": {},
  "bounds": {"west": 13.3, "south": 45.4, "east": 16.6, "north": 46.9},
  "outline": [[[13.3, 45.4], [16.6, 45.4], [16.6, 46.9], [13.3, 46.9], [13.3, 45.4]]],
  "files": [{"role": "basemap", "path": "countries/SI-20261118.pmtiles", "bytes": 7,
    "sha256": "$country_sha256", "minimumZoom": 0, "maximumZoom": 15}]},
 {"id": "US-CO", "group": "US", "build": "20261118", "schema": 4, "names": {"en": "Colorado"},
  "bounds": {"west": -109.1, "south": 37.0, "east": -102.0, "north": 41.0},
  "outline": [[[-109.1, 37.0], [-102.0, 37.0], [-102.0, 41.0], [-109.1, 41.0], [-109.1, 37.0]]],
  "files": [{"role": "basemap", "path": "countries/US-CO-20261118.pmtiles", "bytes": 7,
    "sha256": "$country_sha256", "minimumZoom": 0, "maximumZoom": 15}]}]}
EOF
for key in SI-20261118 SI-detail-extras-20261117 SI-trails-20261117 SI-elevation-20261117 SI-routing-20261117 \
    SI-places-20261117 SI-20261119 US-CO-20261118 US-CO-detail-20261117 AT-20261118; do
    printf 'archive' > "$STUB_BUCKET/countries/$key.pmtiles"
done
run_script "offline-countries prune deletes only the countries' archives of builds the manifest has moved past" \
    "$offline_countries" prune
if expect_status 0 \
    && expect_contains "$output" "deleted countries/SI-20261117.pmtiles" "the output" \
    && expect_contains "$output" "deleted countries/US-CO-detail-20261117.pmtiles" "the output" \
    && expect_contains "$output" "deleted countries/SI-trails-20261117.pmtiles" "the output" \
    && expect_contains "$output" "deleted countries/SI-elevation-20261117.pmtiles" "the output" \
    && expect_contains "$output" "deleted countries/SI-routing-20261117.pmtiles" "the output" \
    && expect_contains "$output" "deleted countries/SI-places-20261117.pmtiles" "the output" \
    && expect_contains "$output" "kept countries/SI-20261119.pmtiles (7 bytes): no later build of its area is listed" \
        "the output" \
    && expect_contains "$output" "7 archives of builds the manifest has moved past, and 2 it does not list kept" \
        "the output"; then
    remaining="$(cd "$STUB_BUCKET/countries" && ls | LC_ALL=C sort | tr '\n' ' ')"
    if [[ "$remaining" != "AT-20261118.pmtiles SI-20261118.pmtiles SI-20261119.pmtiles US-CO-20261118.pmtiles manifest.json " ]]; then
        fail "the bucket holds the wrong countries afterwards" "$remaining"
    else
        pass
    fi
fi

rm "$STUB_BUCKET/countries/SI-20261118.pmtiles"
run_script "offline-countries prune deletes nothing while the manifest lists an archive the bucket lacks" \
    "$offline_countries" prune
if expect_status 1 \
    && expect_contains "$output" "lists countries/SI-20261118.pmtiles, which the bucket does not hold" "the error"; then
    pass
fi

# Only an upload goes on without a manifest on the server: it writes the first.
mv "$STUB_BUCKET/countries/manifest.json" "$bucket_work/countries-manifest.json"
run_script "offline-countries prune deletes nothing while the server has no manifest" \
    "$offline_countries" prune
mv "$bucket_work/countries-manifest.json" "$STUB_BUCKET/countries/manifest.json"
if expect_status 1 \
    && expect_contains "$output" "R2 answered 404 for countries/manifest.json" "the error" \
    && expect_absent "$calls" "DELETE" "the requests"; then
    pass
fi

# A file over what R2 takes in one request (Antarctica's heights are 5.7 GB)
# goes up in parts, naming its SHA-256 beside it as a single request does, and
# the manifest that lists it is written after it. The limit is a few bytes
# here, so a file of nine goes in parts.
mkdir -p "$countries_work/large"
printf 'elevation' > "$countries_work/large/SI-elevation-20261118.pmtiles"
large_sha256="$(shasum -a 256 "$countries_work/large/SI-elevation-20261118.pmtiles" | cut -d ' ' -f 1)"
cat > "$countries_work/large/manifest.json" <<EOF
{"version": 1, "countries": [{"id": "SI", "build": "20261118", "schema": 4, "names": {},
  "bounds": {"west": 13.3, "south": 45.4, "east": 16.6, "north": 46.9},
  "outline": [[[13.3, 45.4], [16.6, 45.4], [16.6, 46.9], [13.3, 46.9], [13.3, 45.4]]],
  "files": [{"role": "elevation", "path": "countries/SI-elevation-20261118.pmtiles", "bytes": 9,
    "sha256": "$large_sha256", "minimumZoom": 12, "maximumZoom": 12}]}]}
EOF
OPENHIKES_R2_LARGEST_PUT_BYTES=4 \
    run_script "offline-countries upload puts a file larger than one request takes up in parts, with its SHA-256" \
    "$offline_countries" upload "$countries_work/large"
if expect_status 0 \
    && expect_contains "$calls" "-X POST -H x-amz-meta-sha256: $large_sha256" "the requests" \
    && expect_contains "$calls" "?uploads" "the requests" \
    && expect_absent "$calls" "-T $countries_work/large/SI-elevation-20261118.pmtiles https" "the requests" \
    && expect_contains "$output" "uploaded countries/SI-elevation-20261118.pmtiles (9 bytes)" "the output" \
    && expect_contains "$output" "wrote countries/manifest.json" "the output" \
    && expect_contains "$(cat "$STUB_BUCKET/countries/SI-elevation-20261118.pmtiles")" "elevation" "the bucket" \
    && expect_contains "$(cat "$STUB_BUCKET/countries/manifest.json")" '"role":"elevation"' "the manifest" \
    && expect_contains "$(cat "$STUB_BUCKET/countries/manifest.json")" '"role":"basemap"' "the manifest"; then
    pass
fi
unset STUB_BUCKET STUB_PROTOMAPS STUB_SERVED_MANIFEST OPENHIKES_VECTOR_ARCHIVE_MANIFEST OPENHIKES_TILE_SERVER \
    OPENHIKES_PROTOMAPS_BUILDS OPENHIKES_PROTOMAPS_INDEX OPENHIKES_VECTOR_ARCHIVES_CACHE OPENHIKES_R2_ENV \
    OPENHIKES_R2_RETRY_SECONDS

echo
if (( failures > 0 )); then
    echo "$failures case(s) failed." >&2
    exit 1
fi
echo "String extraction guard"
current="the source extraction guard rejects hidden copy and accepts localized helpers"
if "$repository_root/Scripts/check-string-extraction.sh" --self-test; then
    pass
else
    fail "the source extraction fixtures failed"
    exit 1
fi

echo "All script smoke tests passed."
