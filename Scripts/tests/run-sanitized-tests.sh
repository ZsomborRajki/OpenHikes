#!/usr/bin/env bash

source "$(dirname "${BASH_SOURCE[0]}")/support.sh"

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

# xcodebuild starts a crashed app again for the tests that are left, and that
# start can be the one that fails. A test begun before it is still a result, in
# the words of Swift Testing (under either of its sets of symbols) or XCTest.
relaunch=$'Restarting after unexpected exit, crash, or test timeout\nEarly unexpected exit, operation never finished bootstrapping'
for begun in '✘ Test "a trim keeps claimed tiles" failed after 0.012 seconds with 1 issue.' \
    '◇ Test trimsCache() started.' \
    '􁁛  Test "a trim keeps claimed tiles" passed after 0.012 seconds.' \
    "Test Case '-[TileCacheTests testTrim]' passed (0.012 seconds)."; do
    run_sanitized "run-sanitized-tests fails a relaunch that never bootstrapped after: $begun" \
        "65:$begun"$'\n'"$relaunch" \
        "0:Test Suite 'All tests' passed"
    if expect_status 1 && expect_attempts 1 \
        && expect_contains "$output" "failed with tests having started" "the annotation"; then
        pass
    fi
done

run_sanitized "run-sanitized-tests retries a run that never bootstrapped, on a fresh bundle" \
    $'65:◇ Test run started.\nThreadSanitizer: SEGV\nEarly unexpected exit, operation never finished bootstrapping' \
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
check 2 output+ "Missing value for --logs"

# The `--` before the command is not a value either.
run_script "run-sanitized-tests needs a value with --result-bundle" \
    "$sanitized_runner" --logs "$work/tsan-unused" --result-bundle -- true
check 2 output+ "Missing value for --result-bundle"

run_script "run-sanitized-tests refuses a call with no command" \
    "$sanitized_runner" --logs "$work/tsan-unused"
check 2
