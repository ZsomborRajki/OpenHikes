#!/usr/bin/env bash
#
# The stubs and the helpers every file in this folder starts from. Sourced, never
# run: Scripts/run-script-tests.sh runs the others, and says what they are for.
#
# The scripts are run for real against recording stubs on PATH (`xcrun`,
# `xcodebuild`, `swiftlint`, `periphery`, `hinge`, `osmium`,
# `pyosmium-up-to-date`, `planetiler`, `gh`, `curl` and more), and against
# fixtures written here. No app is built, no simulator is touched and no file in
# the checkout is changed.

set -euo pipefail

verbose=false
[[ "${1:-}" != --verbose ]] || verbose=true
repository_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# Pin fixture paths once; the suite may itself cross UTC midnight.
export OPENHIKES_SCREENSHOT_DATE=2026-10-27
screenshot_test_date="${OPENHIKES_SCREENSHOT_DATE//-/_}"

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
# exits 1 after it with STUB_LISTING_FAILS set. The iOS Simulator SDK's version is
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

passes=0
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
    passes=$(( passes + 1 ))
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

# Passes the case when the script exited with this status and all that follows
# holds, and fails it at the first that does not: `output+` or `calls+` and a text
# that `$output` or `$calls` has to contain, `output-` or `calls-` and one that it
# must not. A case that asks for more is written with the functions above.
check() {
    expect_status "$1" || return 0
    shift
    while (( $# )); do
        case "$1" in
            output+) expect_contains "$output" "$2" "the output" ;;
            output-) expect_absent "$output" "$2" "the output" ;;
            calls+) expect_contains "$calls" "$2" "the recorded calls" ;;
            calls-) expect_absent "$calls" "$2" "the recorded calls" ;;
            *) fail "check does not know '$1'"; false ;;
        esac || return 0
        shift 2
    done
    pass
}

# Every way out of a file. One that stopped part of the way has failed whatever
# it had passed. Its status does not say so by itself, because an unbound
# variable ends macOS's bash with a 0 here: Scripts/run-script-tests.sh sets
# `at_end` after a file's last line. It reads the count from the file
# SCRIPT_TESTS_TALLY names.
finish() {
    local ended=$?
    rm -rf "$work"
    if (( ended != 0 )) || [[ -n "${SCRIPT_TESTS_TALLY:-}" && "${at_end:-}" != true ]]; then
        fail "the file stopped here, with exit status $ended"
    fi
    [[ -z "${SCRIPT_TESTS_TALLY:-}" ]] || echo "$passes $failures" > "$SCRIPT_TESTS_TALLY"
    (( failures == 0 )) || exit 1
}
trap finish EXIT

ui_tests="$repository_root/Scripts/run-ui-tests.sh"
ui_bundle="OpenHikesUITests"
# One of the tests run-ui-tests.sh pins to its serial pass, for the selection
# checks and for the second pass.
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

export STUB_DEVICES="$work/devices-two-booted.txt"
unset STUB_CONTAINER STUB_XCODEBUILD_STATUS || true

# No case here may reach CloudKit, and a key is the one thing that would let
# one: an upload's dry run with a key reads the real database. So all six names
# are cleared, and a case that is about a key sets its own.
unset OPENHIKES_CLOUDKIT_KEY_ID OPENHIKES_CLOUDKIT_KEY_FILE \
    OPENHIKES_CLOUDKIT_KEY_ID_DEVELOPMENT OPENHIKES_CLOUDKIT_KEY_FILE_DEVELOPMENT \
    OPENHIKES_CLOUDKIT_KEY_ID_PRODUCTION OPENHIKES_CLOUDKIT_KEY_FILE_PRODUCTION

# The line of the first recorded call containing `needle`, or 0.
call_line() {
    local line
    line="$(printf '%s\n' "$calls" | grep -nF -- "$1" | head -1 | cut -d: -f1)"
    printf '%s\n' "${line:-0}"
}

# What the stubbed devicectl says of a Duo's two displays: whether the cover
# and the inner one are active, and which way up they are. An iPhone Duo's set of
# screenshots opens the device before it is shot, so its cases need them too.
duo_displays() {
    printf '{"result":{"displays":[%s,%s]}}\n' \
        "{\"name\":\"LCD\",\"displayId\":1,\"primary\":true,\"active\":$1,\"currentOrientation\":\"$3\"}" \
        "{\"name\":\"LCD-1\",\"displayId\":3,\"primary\":false,\"active\":$2,\"currentOrientation\":\"$3\"}"
}
duo_displays false true rot0 > "$work/displays-open.json"
duo_displays false true rot90 > "$work/displays-sideways.json"

# The R2 keys are a fixture's, shared by every script that signs for the bucket,
# so nothing here could sign for the real one.
r2_keys="$work/r2.env"
cat > "$r2_keys" <<'EOF'
R2_ACCOUNT_ID=stub-account
R2_ACCESS_KEY_ID=stub-key
R2_SECRET_ACCESS_KEY=stub-secret
R2_BUCKET=stub-bucket
EOF

# `run_script` on a machine with no network: every `curl` fails, and prints the
# 000 that `-w "%{http_code}"` gives for no answer.
run_offline() {
    local stub_bin="$work/offline-bin"
    mkdir -p "$stub_bin"
    printf '#!/usr/bin/env bash\n[[ " $* " != *" -w "* ]] || printf 000\nexit 6\n' > "$stub_bin/curl"
    chmod +x "$stub_bin/curl"
    run_script "$@"
}

# For the scripts that upload to the bucket or delete from it: a `curl` that
# stands for Protomaps, the tile server and R2 at once. The bucket is a directory,
# STUB_BUCKET, a file a key, listed, read, written and deleted as R2 would,
# multipart uploads included, whose ETag is S3's: the MD5 of the parts' MD5s
# and their count. A multipart upload sent `If-None-Match: *` is refused with a
# 412 when its key holds an object by the time it is completed, and
# STUB_LANDS_FIRST names a key another upload fills while one is under way.
# STUB_COMPLETIONS says how each request to complete one goes in turn, the last
# word again once they run out: `busy` is a 503, `gone` the 404 of an upload
# that is completed already, `hollow` a 200 whose body is an error, `dropped` a connection that fails before R2 has the
# request, `lost` one that fails after R2 has done it, and `answered` any other.
# Protomaps is STUB_PROTOMAPS, its builds and their index,
# each build's ETag in a file beside it; the tile server serves the manifest
# at STUB_SERVED_MANIFEST, and an archive's TileJSON, at the zoom
# STUB_TILESET_ZOOM says (12), unless STUB_MISSING_ARCHIVES names it.
stub_bucket() {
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
                read -r -a completions <<< "${STUB_COMPLETIONS:-answered}"
                attempt="$(grep -c -- '-X POST .*uploadId=' "$STUB_CALL_LOG")"
                (( attempt <= ${#completions[@]} )) || attempt="${#completions[@]}"
                completion="${completions[attempt - 1]}"
                if [[ "$completion" == busy ]]; then
                    status=503
                elif [[ "$completion" == gone ]]; then
                    status=404
                elif [[ "$completion" == hollow ]]; then
                    printf '<Error><Code>InternalError</Code></Error>' > "$body"
                elif [[ "$completion" == dropped ]]; then
                    printf '000'
                    exit 56
                elif $if_none_match && [[ -f "$STUB_BUCKET/$key" ]]; then
                    status=412
                    printf '<Error><Code>PreconditionFailed</Code></Error>' > "$body"
                else
                    mkdir -p "$(dirname "$STUB_BUCKET/$key")" "$(dirname "$STUB_BUCKET.etags/$key")"
                    parts="$(ls "$uploads" | sort -n)"
                    for part in $parts; do cat "$uploads/$part"; done > "$STUB_BUCKET/$key"
                    for part in $parts; do md5 -q "$uploads/$part"; done | tr -d '\n' | xxd -r -p | md5 -q \
                        | sed "s/\$/-$(wc -w <<< "$parts" | tr -d ' ')/" > "$STUB_BUCKET.etags/$key"
                    rm -rf "$uploads"
                    [[ "$completion" != lost ]] || { printf '000'; exit 52; }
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
    export OPENHIKES_R2_ENV="$r2_keys" OPENHIKES_R2_RETRY_SECONDS=0
    mkdir -p "$STUB_BUCKET" "$STUB_PROTOMAPS"
}
