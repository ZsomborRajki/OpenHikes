#!/usr/bin/env bash

source "$(dirname "${BASH_SOURCE[0]}")/support.sh"

echo "Simulator resolution"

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
