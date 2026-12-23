#!/usr/bin/env bash
#
# Shared xcodebuild output formatting, sourced by Scripts/run-ui-tests.sh and
# Scripts/lib/screenshots.sh. Not executable on its own.
#
# xcbeautify formats the display, and under `--renderer github-actions` turns
# each diagnostic into an inline annotation on the pull request. It is used
# rather than depended on: a machine without it gets a `grep` filter instead.
#
# The raw stream is always tee'd to a log, which is the record: xcbeautify drops
# `measured [Time, s]` lines, the whole product of the launch-metric test in
# Scripts/run-ui-tests.sh, so print_measurement_lines re-emits them from it.

# Lines the script needs that xcbeautify does not emit. Kept in one place
# because both the fallback filter and the post-run re-emission use it.
readonly XCODEBUILD_MEASUREMENT_PATTERN='measured \['

# What a machine without xcbeautify is shown. It matches a serial run's test
# lines and not a parallel one's, which begin `Test case`.
readonly XCODEBUILD_FALLBACK_PATTERN="Test Case|Test Suite .* (passed|failed)|error:|TEST (SUCCEEDED|FAILED)|${XCODEBUILD_MEASUREMENT_PATTERN}"

# The github-actions renderer only when actually running there: a terminal wants
# color and symbols, not `::error` directives.
xcodebuild_output_renderer() {
    if [[ -n "${GITHUB_ACTIONS:-}" ]]; then
        printf 'github-actions'
    else
        printf 'terminal'
    fi
}

# Reads raw xcodebuild output on stdin, writes it verbatim to $1, and prints a
# formatted version to stdout.
#
# Call it as the last element of a pipeline, under `set +e`: ${PIPESTATUS[0]} is
# then xcodebuild's exit status, and ${PIPESTATUS[1]}, this function's own, says
# only whether the raw log was written.
format_xcodebuild_stream() {
    local raw_log="$1"
    local statuses

    if command -v xcbeautify >/dev/null 2>&1; then
        tee "$raw_log" \
            | xcbeautify --renderer "$(xcodebuild_output_renderer)" --disable-logging
    else
        tee "$raw_log" \
            | grep -E "$XCODEBUILD_FALLBACK_PATTERN"
    fi
    statuses=("${PIPESTATUS[@]}")

    # Only the second half of that pipeline is allowed to fail: xcbeautify exits
    # non-zero on a run it read as failing, and grep exits 1 when no line
    # matched. tee is the half that must not, because the raw log is the only
    # record of what the formatter drops: measurements, sanitizer reports and
    # crashes.
    if (( statuses[0] != 0 )); then
        echo "error: could not write the raw xcodebuild log to $raw_log." >&2
        return 1
    fi
}

# Re-emits the measurement lines xcbeautify swallows, from the raw log written
# by format_xcodebuild_stream. A no-op when the run produced none, so the
# functional suites stay silent.
print_measurement_lines() {
    local raw_log="$1"

    [[ -f "$raw_log" ]] || return 0
    command -v xcbeautify >/dev/null 2>&1 || return 0

    local measurements
    measurements="$(grep -E "$XCODEBUILD_MEASUREMENT_PATTERN" "$raw_log" || true)"
    [[ -n "$measurements" ]] || return 0

    printf '\nMeasurements:\n%s\n' "$measurements"
}
