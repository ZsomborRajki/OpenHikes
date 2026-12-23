#!/usr/bin/env bash

set -euo pipefail

repository_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=lib/xcodebuild-output.sh
source "$repository_root/Scripts/lib/xcodebuild-output.sh"
# shellcheck source=lib/simulator.sh
source "$repository_root/Scripts/lib/simulator.sh"
# shellcheck source=lib/args.sh
source "$repository_root/Scripts/lib/args.sh"
# shellcheck source=lib/lock.sh
source "$repository_root/Scripts/lib/lock.sh"
project="$repository_root/OpenHikes.xcodeproj"
scheme="OpenHikesUI"
bundle="OpenHikesUITests"
# Every functional class in the bundle. `ScreenshotUITests` is the one
# `XCTestCase` deliberately absent, because the screenshot scripts run it. Any
# other class missing here is never run by --all, so Scripts/run-script-tests.sh
# fails for it.
suites=(
  OpenHikesUITests
  HikeOrderUITests
  HikeLinkUITests
  LibraryLinesUITests
  MapModesUITests
  MapScreenAlertUITests
  OfflineMapsUITests
  OrientationUITests
  RecordingUITests
  TrailMakerUITests
  WalkUITests
  PhotoUITests
  PlaceUITests
  SettingsUITests
  RouteColoringUITests
  CommunityUITests
  CommunityCuratedUITests
  CommunityCommonsPhotosUITests
  CommunityPhotoUITests
  CommunityPhotoPinUITests
  CommunityPublishedPhotosUITests
  CommunityReviewUITests
  FirstRunTipsUITests
  AccessibilityUITests
  AccessibilityLabelUITests
)
# Measurement rather than automation, so --all leaves them out: they assert
# nothing and only cost launches. Naming one explicitly still runs it.
measurement_tests=(OpenHikesUITests/testLaunchPerformance)

# Tests that time out while the clones are still booting and pass on their own.
# They run after the parallel pass, on one simulator. A test that fails with
# `--suite <class> --test <name>` is broken and does not belong here. Whatever
# runs first on a cold clone can time out, so --retry is the general answer and
# this list is for a test that keeps failing with it.
serial_tests=(
  AccessibilityUITests/testBlockedHikersSectionPassesAccessibilityAudit
  RecordingUITests/testDiscardingARecordingLeavesTheSheetChromeWhereItWas
  RecordingUITests/testPausingAndResumingARecording
)
default_suite="RecordingUITests"
default_test="testASnappedRecordingIsSavedThenCheckedInEditRoute"
# xcodebuild spreads whole classes, so a parallel run lasts at least as long as
# the longest one. Four clones finished in 15 minutes on a 16-core Mac, against
# 18.5 on three. More is unmeasured.
default_parallel_workers=4

device="${OPENHIKES_SIMULATOR_NAME:-iPhone 18 Pro}"
# Where the build lands. Empty means Xcode's shared derived-data directory. A
# second run into one directory waits on the first one's build lock and prints
# nothing while it waits, so a second session needs a path of its own.
derived_data="${OPENHIKES_DERIVED_DATA:-}"
# The products to test, when they are already built. Empty means the run builds
# them itself.
xctestrun=""
test_name="$default_test"
suite=""
run_all=false
verbose=false
dry_run=false
retry=false
# Whether the caller said either way, so the default below can tell "not asked"
# from "asked for off".
retry_set=false
result_bundle=""
parallel_workers=""
serial=false
# Whether this run claims the simulator it resolves. See
# `acquire_device_lock`.
device_lock=true
# Where those claims are recorded: outside the repository, where a lock file
# would be linted, and under a stable per-user path rather than $TMPDIR, because
# the run it has to be visible to is in another terminal. The variable is
# Scripts/run-script-tests.sh's.
device_lock_root="${OPENHIKES_UI_TEST_LOCK_DIR:-${HOME:-/tmp}/Library/Caches/OpenHikes/ui-test-locks}"
# The lock this run holds, so the cleanup trap knows whether to release one.
held_device_lock=""

usage() {
    cat <<EOF
Usage: Scripts/run-ui-tests.sh [options]

Runs the simulator UI automation in $bundle. With no options it runs
$default_suite/$default_test, which records a short
simulated hike, reviews the snapped route, and saves it.

Functional classes: ${suites[*]}

A parallel --all runs in two passes: the classes across simulator clones, then
the tests in \`serial_tests\` on their own, on this one simulator. They are
pinned there because they fail on a timeout while the clones are still booting
and pass when the machine is quiet — see the comment on that list, including
why a test that fails serially must not be added to it.
Pinned now: ${serial_tests[*]}

Two runs cannot share a simulator, and they cannot share a derived-data
directory either: the first collision arrives as tests killed mid-gesture, the
second as a run that prints nothing for an hour. So a run claims the device it
resolved and refuses to start on one another run holds. Give a second session
its own with --device, and its own build with --derived-data.

Options:
  --device <name|udid>    Simulator name or UDID (default: $device)
  --suite <name>          Test class to run (default: $default_suite)
  --test <name>           Test method to run (default: $default_test)
  --all                   Run every functional test in every class
  --retry                 Re-run a failing test once (on by default for a bare --all)
  --no-retry              Turn that off, so a flake fails the run
  --parallel [N]          Override the worker count (needs --all without --suite)
  --serial                Run in one simulator, the way --all used to
  --result-bundle <path>  Write an .xcresult bundle for inspection; a parallel
                          --all writes its pinned pass beside it, as
                          <name>-serial.xcresult
  --derived-data <path>   Build here instead of Xcode's shared derived data
  --xctestrun <path>      Build nothing, and test the products beside this
                          .xctestrun file, which \`xcodebuild
                          build-for-testing\` left in Build/Products. Fails
                          when a class or test asked for ran nothing there,
                          and a skipped test counts as nothing
  --no-device-lock        Start even when another run holds this simulator
  --verbose               Show the full xcodebuild output
  --list                  List the available test methods
  --dry-run               Print the xcodebuild invocation and exit
  -h, --help              Show this help

Examples:
  Scripts/run-ui-tests.sh
  Scripts/run-ui-tests.sh --test testImportsBundledGPXAndOpensItsDetails
  Scripts/run-ui-tests.sh --suite AccessibilityUITests --all
  Scripts/run-ui-tests.sh --all --device 'iPhone 18 Pro Max'
  Scripts/run-ui-tests.sh --all --serial
  Scripts/run-ui-tests.sh --all --device OH-second --derived-data .dd-second
EOF
}

# Test methods in one class, or in every functional class when given none.
list_tests() {
    local target_suites=("$@")
    if [[ ${#target_suites[@]} -eq 0 ]]; then
        target_suites=("${suites[@]}")
    fi
    local name
    for name in "${target_suites[@]}"; do
        # Every file the class is written across: a suite can be split into
        # `Suite+Something.swift` extensions.
        cat "$repository_root/$bundle/$name"*.swift \
            | sed -nE "s/^[[:space:]]*func (test[A-Za-z0-9_]+)\(\).*/$name\/\1/p" \
            | sort -u
    done
}

# The class a test method belongs to, so --test alone still works.
suite_for_test() {
    local wanted="$1"
    local entry
    while read -r entry; do
        if [[ "${entry#*/}" == "$wanted" ]]; then
            echo "${entry%%/*}"
            return 0
        fi
    done < <(list_tests)
    return 1
}

# Says who has the device, and what to do about it.
refuse_busy_device() {
    local holder="$1" lock="$2"
    echo "Another UI-test run (pid ${holder:-unknown}) is using $device ($device_udid)." >&2
    echo "Two xcodebuild runs cannot share a simulator: the second install tears" >&2
    echo "the first run's app out from under it, and the failure lands on" >&2
    echo "whichever test happened to be executing, with no assertion and no" >&2
    echo "diagnostic." >&2
    echo "Wait for that run, pass --device <name|udid> to use another simulator," >&2
    echo "or --no-device-lock to start anyway." >&2
    if [[ -z "$holder" ]]; then
        echo "Its lock names no process. If no run is using the device, one was" >&2
        echo "killed as it took it: delete $lock." >&2
    fi
}

# Claims $device_udid for this run, or explains who has it and fails. The second
# it waits is for a run that is just letting go, or has not written its PID yet,
# so that a refusal can name it. A machine that cannot write the lock at all
# gets a warning and its run.
acquire_device_lock() {
    local lock="$device_lock_root/$device_udid.lock"
    if ! mkdir -p "$device_lock_root" 2>/dev/null; then
        echo "Could not record a device lock under $device_lock_root." >&2
        echo "Continuing without one; nothing here will notice a second run." >&2
        return 0
    fi

    if ! take_lock "$lock" 1; then
        refuse_busy_device "$lock_holder" "$lock"
        return 1
    fi
    held_device_lock="$lock"
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --device)
            require_value "$1" "${2:-}"
            device="$2"
            shift 2
            ;;
        --suite)
            require_value "$1" "${2:-}"
            suite="$2"
            shift 2
            ;;
        --test)
            require_value "$1" "${2:-}"
            test_name="$2"
            shift 2
            ;;
        --all)
            run_all=true
            shift
            ;;
        --no-retry)
            retry=false
            retry_set=true
            shift
            ;;
        --retry)
            retry=true
            retry_set=true
            shift
            ;;
        --parallel)
            # The count is optional, so the next argument is only consumed when
            # it looks like one. `--parallel --all` must not swallow `--all`.
            if [[ -n "${2:-}" && "$2" != -* ]]; then
                if [[ ! "$2" =~ ^[0-9]+$ ]] || (( $2 < 2 )); then
                    echo "--parallel takes a worker count of 2 or more, not '$2'." >&2
                    exit 2
                fi
                parallel_workers="$2"
                shift 2
            else
                parallel_workers="$default_parallel_workers"
                shift
            fi
            ;;
        --serial)
            serial=true
            shift
            ;;
        --result-bundle)
            require_value "$1" "${2:-}"
            result_bundle="$2"
            shift 2
            ;;
        --derived-data)
            require_value "$1" "${2:-}"
            derived_data="$2"
            shift 2
            ;;
        --xctestrun)
            require_value "$1" "${2:-}"
            xctestrun="$2"
            shift 2
            ;;
        --no-device-lock)
            device_lock=false
            shift
            ;;
        --verbose)
            verbose=true
            shift
            ;;
        --list)
            list_tests ${suite:+"$suite"}
            exit 0
            ;;
        --dry-run)
            dry_run=true
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "Unknown option: $1" >&2
            usage >&2
            exit 2
            ;;
    esac
done

if [[ -n "$suite" ]] && ! printf '%s\n' "${suites[@]}" | grep -qx "$suite"; then
    echo "Unknown suite: $suite" >&2
    echo "Available suites: ${suites[*]}" >&2
    exit 2
fi

if [[ -n "$xctestrun" && ! -f "$xctestrun" ]]; then
    echo "No .xctestrun file at $xctestrun." >&2
    exit 2
fi

if [[ "$serial" == true && -n "$parallel_workers" ]]; then
    echo "--serial and --parallel contradict each other; pass one." >&2
    exit 2
fi

# xcodebuild spreads classes, never the methods inside one, so a run scoped to
# one class or method would boot clones that sit idle. An explicit --parallel
# there is refused rather than quietly downgraded.
if [[ -n "$parallel_workers" ]] && { [[ "$run_all" != true ]] || [[ -n "$suite" ]]; }; then
    echo "--parallel needs --all without --suite." >&2
    echo "xcodebuild spreads whole classes, so one class or one test cannot be spread." >&2
    exit 2
fi

# A bare `--all` parallelises without being asked, because it is the line every
# document tells a contributor to run. Everything narrower stays serial, CI's
# `--suite` runs included.
if [[ -z "$parallel_workers" && "$serial" != true ]] \
    && [[ "$run_all" == true && -z "$suite" ]]; then
    parallel_workers="$default_parallel_workers"
fi

# A bare `--all` also retries its failures, because the clones booting at once
# make the machine slow enough for a tight wait to give up. A run on one
# simulator does not: a retry there only delays a real failure, so one that
# wants it passes `--retry`. `--no-retry` turns it off.
if [[ "$retry_set" != true && "$run_all" == true && -z "$suite" && "$serial" != true ]]; then
    retry=true
fi

# Both things a run leaves on the machine are released by one trap, installed
# before either is taken.
raw_log=""
release_run_state() {
    if [[ -n "$raw_log" ]]; then
        rm -f "$raw_log" || true
    fi
    if [[ -n "$held_device_lock" ]]; then
        rm -rf "$held_device_lock" || true
    fi
}
trap release_run_state EXIT

command -v xcodebuild >/dev/null 2>&1 || {
    echo "xcodebuild is required. Install Xcode first." >&2
    exit 1
}

command -v xcrun >/dev/null 2>&1 || {
    echo "xcrun is required. Install the Xcode command-line tools first." >&2
    exit 1
}

if [[ ! -d "$project" ]]; then
    echo "Project not found: $project" >&2
    exit 1
fi

# Resolved once, for both the destination and the simctl calls below: see
# Scripts/lib/simulator.sh.
if ! device_udid="$(resolve_simulator_udid "$device")"; then
    exit 2
fi

# Scoped to the named classes rather than to the bundle, so a class that is in
# the bundle but not in the list above is never picked up by accident.
only_testing=()
skip_testing=()
# What the serial pass will run. Empty unless this is a parallel `--all`.
pinned_testing=()
if [[ "$run_all" == true ]]; then
    if [[ -n "$suite" ]]; then
        only_testing=(-only-testing:"$bundle/$suite")
    else
        for name in "${suites[@]}"; do
            only_testing+=(-only-testing:"$bundle/$name")
        done
    fi
    # Only the ones inside the scope above, so xcodebuild is never handed a
    # skip for a class it was not asked to run.
    for entry in "${measurement_tests[@]}"; do
        if [[ -z "$suite" || "${entry%%/*}" == "$suite" ]]; then
            skip_testing+=(-skip-testing:"$bundle/$entry")
        fi
    done
    # The pinned ones go into a serial pass after this one, only when this one
    # is parallel: a serial run is already the quiet one they are pinned for,
    # and splitting it would cost a second build and launch.
    if [[ -n "$parallel_workers" ]]; then
        for entry in "${serial_tests[@]}"; do
            skip_testing+=(-skip-testing:"$bundle/$entry")
            pinned_testing+=(-only-testing:"$bundle/$entry")
        done
    fi
else
    if [[ -z "$suite" ]]; then
        if ! suite="$(suite_for_test "$test_name")"; then
            echo "Unknown test: $test_name" >&2
            echo "Available tests:" >&2
            list_tests >&2
            exit 2
        fi
    elif ! list_tests "$suite" | grep -qx "$suite/$test_name"; then
        echo "Unknown test: $suite/$test_name" >&2
        echo "Available tests:" >&2
        list_tests "$suite" >&2
        exit 2
    fi
    only_testing=(-only-testing:"$bundle/$suite/$test_name")
fi

# Everything both passes share. The scoping flags and the fan-out are added per
# pass below.
destination="platform=iOS Simulator,id=$device_udid"
if [[ -n "$xctestrun" ]]; then
    # The file carries the settings of the scheme it was built with, which need
    # not be this one's: coverage is nobody's here, and only `--parallel` below
    # asks for clones.
    base_command=(
        xcodebuild test-without-building
        -xctestrun "$xctestrun"
        -destination "$destination"
        -enableCodeCoverage NO
    )
else
    base_command=(
        xcodebuild test
        -project "$project"
        -scheme "$scheme"
        -destination "$destination"
        # A machine that has not trusted SwiftLintPlugins' fingerprint — any
        # fresh CI runner — cannot build the app target without this.
        -skipPackagePluginValidation
    )
fi
if [[ -n "$derived_data" ]]; then
    base_command+=(-derivedDataPath "$derived_data")
fi
if [[ "$retry" == true ]]; then
    base_command+=(-retry-tests-on-failure -test-iterations 2)
fi
# No sysdiagnose at the end of a run: on Xcode 27 its `simctl diagnose` hangs
# until its 600-second timeout, green runs included. What a failure needs is in
# the result bundle: the screen recording, the screenshots and the failure
# message.
base_command+=(-collect-test-diagnostics never)

command=(
    "${base_command[@]}"
    "${only_testing[@]}"
    "${skip_testing[@]+"${skip_testing[@]}"}"
)
# Clones, not a second xcodebuild against the same device, which would install
# over the first (*A second session on this machine* in AGENTS.md). They are
# made from the device resolved above, so they inherit the location cleared
# below and any `simctl privacy` grant.
#
# They live in a device set of their own, which `simctl list devices` does not
# show, and xcodebuild deletes them when the run ends. A run killed part-way can
# leave some there:
#
#   xcrun simctl --set ~/Library/Developer/XCTestDevices list devices
if [[ -n "$parallel_workers" ]]; then
    command+=(
        -parallel-testing-enabled YES
        -parallel-testing-worker-count "$parallel_workers"
    )
elif [[ -n "$xctestrun" ]]; then
    command+=(-parallel-testing-enabled NO)
fi
if [[ -n "$result_bundle" ]]; then
    command+=(-resultBundlePath "$result_bundle")
fi

# xcodebuild refuses to write over an existing bundle, so the pinned pass gets
# one of its own beside the one named, `<name>-serial.xcresult`. Without it the
# evidence of the tests that fail first on a busy machine is only under derived
# data, under a generated name.
pinned_command=("${base_command[@]}" "${pinned_testing[@]+"${pinned_testing[@]}"}")
if [[ -n "$xctestrun" ]]; then
    pinned_command+=(-parallel-testing-enabled NO)
fi
pinned_result_bundle=""
if [[ -n "$result_bundle" ]] && (( ${#pinned_testing[@]} > 0 )); then
    pinned_result_bundle="${result_bundle%/}"
    pinned_result_bundle="${pinned_result_bundle%.xcresult}-serial.xcresult"
    pinned_command+=(-resultBundlePath "$pinned_result_bundle")
fi

if [[ -n "$xctestrun" ]]; then
    echo "Already built: $xctestrun"
else
    echo "Scheme: $scheme"
fi
echo "Simulator: $device ($device_udid)"
if [[ -n "$derived_data" ]]; then
    echo "Derived data: $derived_data"
fi
echo "Running: ${only_testing[*]#-only-testing:}"
if [[ -n "$parallel_workers" ]]; then
    echo "Workers: $parallel_workers simulator clones"
fi
if [[ -n "$result_bundle" ]]; then
    echo "Result bundle: $result_bundle"
fi
if [[ -n "$pinned_result_bundle" ]]; then
    echo "Pinned pass result bundle: $pinned_result_bundle"
fi

if [[ "$dry_run" == true ]]; then
    printf '%q ' "${command[@]}"
    printf '\n'
    # The second invocation will run too, so it is printed too.
    if (( ${#pinned_testing[@]} > 0 )); then
        printf '%q ' "${pinned_command[@]}"
        printf '\n'
    fi
    exit 0
fi

# Past the dry run deliberately: a mode that only prints must not claim a
# device.
if [[ "$device_lock" == true ]] && ! acquire_device_lock; then
    exit 2
fi

# xcodebuild refuses to write over an existing bundle. Past the dry run too,
# which must leave the path the caller named as it was.
if [[ -n "$result_bundle" ]]; then
    rm -rf "$result_bundle"
fi
if [[ -n "$pinned_result_bundle" ]]; then
    rm -rf "$pinned_result_bundle"
fi

# UI automation drives Core Location, so a location left over from
# Scripts/simulate-hike.sh would fight the test for the simulator's position.
xcrun simctl location "$device_udid" clear >/dev/null 2>&1 || true

# An app the run before left up is ended here, before xcodebuild installs over
# it. Left to the first test, its launch has to end an app the install has
# already replaced, and that can hang for a minute and fail the test.
xcrun simctl terminate "$device_udid" tappium.com.OpenHikes >/dev/null 2>&1 || true

# The raw stream is kept because the formatter drops lines: see
# Scripts/lib/xcodebuild-output.sh. One file serves both passes, since the first
# one's output has been read out of it by the time the second begins.
if [[ "$verbose" != true || -n "$xctestrun" ]]; then
    raw_log="$(mktemp -t openhikes-ui-tests)"
fi

# Every verdict in a raw log, one a line: `RecordingUITests/testSomething passed`.
#
# xcodebuild has two spellings for this, and they share nothing but the
# words:
#
#   Test Case '-[OpenHikesUITests.RecordingUITests testSomething]' passed (12.0 seconds).
#   Test case 'RecordingUITests.testSomething()' passed on 'Clone 1 of X' (12.0 seconds).
#
# The first is what a serial run prints and the second what a parallel one does,
# and neither prints the other. Both are reduced to
# `RecordingUITests/testSomething passed`.
test_verdicts() {
    sed -nE \
        -e "s/.*Test Case '-\\[[A-Za-z0-9_]+\\.([A-Za-z0-9_]+) ([A-Za-z0-9_]+)\\]' (passed|failed).*/\\1\\/\\2 \\3/p" \
        -e "s/.*Test case '([A-Za-z0-9_]+)\\.([A-Za-z0-9_]+)\\(\\)' (passed|failed).*/\\1\\/\\2 \\3/p" \
        "$1"
}

# The tests a pass ended up failing, and the ones that only passed on a second
# attempt, named together underneath it: a single mark among a hundred green
# lines, four clones' interleaved, is one nobody sees. The retried ones are
# printed on a green run too, because `-retry-tests-on-failure` makes a test
# that failed once indistinguishable from one that always passes.
print_test_outcomes() {
    local raw_log="$1"

    [[ -f "$raw_log" ]] || return 0

    local outcomes
    outcomes="$(test_verdicts "$raw_log")"
    [[ -n "$outcomes" ]] || return 0

    # Every verdict a test got, gathered under its name: one with no `passed`
    # among them failed, and one with both was retried.
    local failed retried
    failed="$(
        printf '%s\n' "$outcomes" \
            | awk '{ seen[$1] = seen[$1] " " $2 }
                   END { for (test in seen) if (seen[test] !~ /passed/) print "  " test }' \
            | sort
    )"
    retried="$(
        printf '%s\n' "$outcomes" \
            | awk '{ seen[$1] = seen[$1] " " $2 }
                   END {
                       for (test in seen)
                           if (seen[test] ~ /passed/ && seen[test] ~ /failed/) print "  " test
                   }' \
            | sort
    )"

    [[ -z "$failed" ]] || printf '\nFailed:\n%s\n' "$failed"
    [[ -z "$retried" ]] || printf '\nPassed on a retry:\n%s\n' "$retried"
}

# The classes and tests a pass on built products was asked for that ran nothing,
# given as its `-only-testing:` flags.
#
# The names were checked against this checkout and the products came from
# elsewhere, and xcodebuild ignores a name they lack and passes. A skipped test
# is not a test that ran: it asserted nothing either.
print_unrun_selections() {
    local raw_log="$1"
    shift
    local verdicts selection
    verdicts="$(test_verdicts "$raw_log")"
    for selection in "$@"; do
        selection="${selection#-only-testing:"$bundle"/}"
        if [[ "$selection" == */* ]]; then
            grep -qE "^$selection (passed|failed)$" <<< "$verdicts" || printf '  %s\n' "$selection"
        else
            grep -qE "^$selection/[A-Za-z0-9_]+ (passed|failed)$" <<< "$verdicts" || printf '  %s\n' "$selection"
        fi
    done
}

# One xcodebuild, formatted or raw. Sets `status` and `raw_log_status` rather
# than returning them, because whether the tests passed and whether their log
# survived are two facts a caller has to tell apart.
run_xcodebuild() {
    local -a invocation=("$@")
    status=0
    raw_log_status=0
    if [[ "$verbose" == true && -z "$raw_log" ]]; then
        "${invocation[@]}" || status=$?
        return 0
    fi
    if [[ "$verbose" == true ]]; then
        set +e
        "${invocation[@]}" 2>&1 | tee "$raw_log"
        local -a verbose_statuses=("${PIPESTATUS[@]}")
        set -e
        status="${verbose_statuses[0]}"
        raw_log_status="${verbose_statuses[1]}"
        return 0
    fi

    set +e
    "${invocation[@]}" 2>&1 | format_xcodebuild_stream "$raw_log"
    local -a statuses=("${PIPESTATUS[@]}")
    set -e
    status="${statuses[0]}"
    raw_log_status="${statuses[1]}"

    print_measurement_lines "$raw_log"
    print_test_outcomes "$raw_log"
}

status=0
raw_log_status=0
unrun=""
run_xcodebuild "${command[@]}"
if [[ -n "$xctestrun" ]]; then
    unrun="$(print_unrun_selections "$raw_log" "${only_testing[@]}")"
fi

# The pinned tests, on this one simulator, after the clones have gone. Run even
# when the pass above failed, and its failure kept: skipping them would never
# say that they were not asked about.
if (( ${#pinned_testing[@]} > 0 )); then
    parallel_status="$status"
    parallel_raw_log_status="$raw_log_status"
    echo "Pinned to one simulator: ${pinned_testing[*]#-only-testing:}"
    run_xcodebuild "${pinned_command[@]}"
    if [[ -n "$xctestrun" ]]; then
        pinned_unrun="$(print_unrun_selections "$raw_log" "${pinned_testing[@]}")"
        unrun+="${unrun:+${pinned_unrun:+$'\n'}}$pinned_unrun"
    fi
    # Both statuses keep the worse of the two passes. A green second pass must
    # not report over a red first one, and a log that landed the second time
    # does not bring back the output of the first.
    if (( parallel_status != 0 )); then
        status="$parallel_status"
    fi
    if (( parallel_raw_log_status != 0 )); then
        raw_log_status="$parallel_raw_log_status"
    fi
fi

if (( status != 0 )); then
    echo "UI tests failed. Re-run with --verbose for the full log." >&2
    exit "$status"
fi

# Reached only when xcodebuild itself passed, so nothing here can hide its
# status. What xcbeautify cannot parse (a crash with no diagnostic, a sanitizer
# report, the launch measurement) is only in the raw log, so a run that lost it
# has not passed.
if (( raw_log_status != 0 )); then
    echo "The raw xcodebuild log could not be written, so this run kept no full output." >&2
    echo "Re-run with --verbose to see it." >&2
    exit 1
fi

if [[ -n "$unrun" ]]; then
    printf 'No test ran for these, so the products at %s may not hold them:\n%s\n' "$xctestrun" "$unrun" >&2
    exit 1
fi

echo "UI tests passed."
