#!/usr/bin/env bash
#
# Runs the Thread sanitizer job's test command, and runs it a second time only
# when the first never reached a test.
#
# TSan's shadow memory multiplies every allocation, and on a loaded runner the
# host app can die before its first test: `ThreadSanitizer: SEGV`, then "never
# finished bootstrapping", with no test run and no race reported. That is the
# machine, and that shape alone is attempted again. A reported race fails at
# once, and so does a run that failed with tests having started: a wider retry
# would turn the job into one that retries until it is green.
#
# The command is the workflow's, passed after `--`, so the selection stays
# beside the comments that argue for it. Its output is not piped through
# xcbeautify, which drops a `WARNING: ThreadSanitizer: data race` block whole:
# it is copied to the log as it is and to a file per attempt
# (`<logs>/tsan-attempt-<n>.log`), which is what the decision reads. The result
# bundle is removed before each attempt, because `xcodebuild` refuses to write
# over one.
#
# Exit status:
#   0  an attempt passed
#   1  a race, a failure with tests started, or every attempt died first
#   2  bad usage

set -uo pipefail

# shellcheck source=lib/args.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/args.sh" || exit 1

attempts=2

usage() {
    cat <<'EOF'
Usage: Scripts/run-sanitized-tests.sh --logs <dir> [--result-bundle <path>] -- <command> [args...]

Runs the command, retrying it once only when its log shows it never reached a
test. A reported data race or a test failure is never retried.

Options:
  --logs <dir>             Where each attempt's log is written
  --result-bundle <path>   Removed before each attempt
EOF
}

logs=""
result_bundle=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        --logs)
            require_value "$1" "${2:-}"
            logs="$2"
            shift 2
            ;;
        --result-bundle)
            require_value "$1" "${2:-}"
            result_bundle="$2"
            shift 2
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        --)
            shift
            break
            ;;
        *)
            echo "error: unknown option '$1'." >&2
            usage >&2
            exit 2
            ;;
    esac
done

if [[ -z "$logs" || $# -eq 0 ]]; then
    echo "error: give --logs and the command to run after --." >&2
    usage >&2
    exit 2
fi

mkdir -p "$logs"

# Whether a log has a test begun or ended in it, in Swift Testing's words,
# whatever symbol leads them, or XCTest's. The start of the whole run is neither.
reached_a_test() {
    [[ -n "$(grep -aE ' Test .*(started\.|(passed|failed) after )|Test [Cc]ase .*(started|passed|failed)' "$1" \
        | grep -av ' Test run started')" ]]
}

for (( attempt = 1; attempt <= attempts; attempt++ )); do
    log="$logs/tsan-attempt-${attempt}.log"
    [[ -z "$result_bundle" ]] || rm -rf "$result_bundle"
    "$@" 2>&1 | tee "$log"
    if [[ "${PIPESTATUS[0]}" == 0 ]]; then
        exit 0
    fi

    if grep -q 'ThreadSanitizer: data race' "$log"; then
        echo "::error::ThreadSanitizer reported a data race — see the raw log above."
        exit 1
    fi

    # A bootstrap that failed is not enough: xcodebuild prints it for the
    # relaunch after a crash too, with tests already behind it.
    if reached_a_test "$log" || ! grep -qE 'never finished bootstrapping|while preparing to run tests' "$log"; then
        echo "::error::The TSan run failed with tests having started; this is a result, not the machine."
        exit 1
    fi

    echo "::warning::Attempt ${attempt} died before running a test (no race, no test result)."
done

echo "::error::The app never finished bootstrapping under TSan in ${attempts} attempts."
exit 1
