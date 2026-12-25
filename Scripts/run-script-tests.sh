#!/usr/bin/env bash
#
# Smoke tests for the shell scripts and the Swift tools under Scripts/, which no
# Swift suite can reach. A script joins when a wrong answer from it would be
# quiet: a check that passes about nothing, a run on the wrong simulator, a file
# uploaded over another.
#
# Scripts/tests has a file for each script, under the script's own name. A file
# of Scripts/lib that several scripts share has one too, and one that a single
# script uses is tested in that script's. test-plan.sh is about no script: it
# holds OpenHikes.xctestplan to running the unit tests one at a time. Each file
# runs in a shell of its own, on the stubs of Scripts/tests/support.sh, so
# nothing one leaves behind reaches another.

set -euo pipefail

tests="$(cd "$(dirname "${BASH_SOURCE[0]}")/tests" && pwd)"

usage() {
    cat <<'EOH'
Usage: Scripts/run-script-tests.sh [--verbose] [<name>...]

Runs the repository's shell scripts against stubbed
xcrun/xcodebuild/swiftlint/periphery/hinge/osmium/pyosmium-up-to-date and
asserts what they sent where. A name is a file of Scripts/tests without its
.sh, such as `lint` for the cases of Scripts/lint.sh. With none, all of them run.

Options:
  --verbose       Print each script's own output too
  -h, --help      Show this help

Exit status:
  0   every case passed
  1   a case failed, or a file stopped before its end or ran no case
  2   an unknown option
  64  a name that Scripts/tests has no file for
EOH
}

# The largest first, so that none of the long ones is begun last.
known=()
while IFS= read -r file; do
    [[ "$file" == support.sh ]] || known+=("${file%.sh}")
done < <(cd "$tests" && ls -S)

verbose=""
show_help=false
named=" "
# Every argument, and --help only once the whole line has been checked.
while [[ $# -gt 0 ]]; do
    case "$1" in
        --verbose)
            verbose=--verbose
            ;;
        -h|--help)
            show_help=true
            ;;
        -*)
            echo "error: unknown option '$1'." >&2
            usage >&2
            exit 2
            ;;
        *)
            if [[ "$1" == support || "$1" == */* || ! -f "$tests/$1.sh" ]]; then
                echo "error: Scripts/tests has no file for '$1'. It has these:" >&2
                printf '%s\n' "${known[@]}" | sort | sed 's/^/  /' >&2
                exit 64
            fi
            named+="$1 "
            ;;
    esac
    shift
done

if [[ "$show_help" == true ]]; then
    usage
    exit 0
fi

chosen=()
for name in "${known[@]}"; do
    [[ "$named" != " " && "$named" != *" $name "* ]] || chosen+=("$name")
done

results="$(mktemp -d -t openhikes-script-tests)"
trap 'rm -rf "$results"' EXIT

# <results> <tests> <--verbose or nothing> <name>
run_file() {
    printf '\n%s\n' "$4"
    SCRIPT_TESTS_TALLY="$1/$4" bash -c 'source "$0" "$@"; at_end=true' "$2/$4.sh" ${3:+"$3"}
}

# One file prints as it runs. Of several, four at once, each is printed whole
# when it ends: the longest takes a fifth of the time of all, so more at once
# would soon only wait for it. A status is not read here, because the count says
# more.
if (( ${#chosen[@]} == 1 )); then
    run_file "$results" "$tests" "$verbose" "${chosen[0]}" || true
else
    at_once="$(sysctl -n hw.ncpu)"
    (( at_once <= 4 )) || at_once=4
    export -f run_file
    printf '%s\n' "${chosen[@]}" | xargs -n 1 -P "$at_once" bash -c '
        run_file "$@" > "$1/$4.log" 2>&1
        lockf -k "$1/.printing" cat "$1/$4.log"
    ' _ "$results" "$tests" "$verbose"
fi

echo
passed=0
wrong=()
while IFS= read -r name; do
    # A file that was killed leaves no count.
    read -r file_passed file_failed <<< "$(cat "$results/$name" 2>/dev/null || true)" || true
    note=""
    if [[ -z "$file_passed" ]]; then
        note="  stopped before its end"
    elif (( file_failed > 0 )); then
        note="  $file_failed failed"
    elif (( file_passed == 0 )); then
        note="  ran no case"
    fi
    printf '  %-26s %4d%s\n' "$name" "${file_passed:-0}" "$note"
    passed=$(( passed + ${file_passed:-0} ))
    [[ -z "$note" ]] || wrong+=("$name")
done < <(printf '%s\n' "${chosen[@]}" | sort)

if (( ${#wrong[@]} > 0 )); then
    echo "$passed cases passed. These files did not: ${wrong[*]}" >&2
    exit 1
fi
echo "All $passed cases passed."
