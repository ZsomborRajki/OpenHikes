#!/usr/bin/env bash

source "$(dirname "${BASH_SOURCE[0]}")/support.sh"

# The script is this suite's own, so these cases run a copy of it, beside files
# written here.
suite="$work/suite"
mkdir -p "$suite/Scripts/tests"
cp "$repository_root/Scripts/run-script-tests.sh" "$suite/Scripts/"
cp "$repository_root/Scripts/tests/support.sh" "$suite/Scripts/tests/"
write_file() {
    printf 'source "$(dirname "${BASH_SOURCE[0]}")/support.sh"\n%s\n' "$2" > "$suite/Scripts/tests/$1.sh"
}
write_file first $'run_script "the first case" true\npass\nrun_script "the second case" true\npass'
write_file second $'run_script "the third case" echo spoken\npass'

run_script "run-script-tests runs every file, and counts the cases of each and of all" \
    "$suite/Scripts/run-script-tests.sh"
if expect_status 0 \
    && expect_contains "$output" "ok    the second case" "the output" \
    && expect_contains "$(tr -s ' ' <<< "$output")" $'\n first 2\n second 1\nAll 3 cases passed.' "the output" \
    && expect_absent "$output" "spoken" "the output"; then
    pass
fi

run_script "run-script-tests runs the file it is given and no other, and shows what its scripts print" \
    "$suite/Scripts/run-script-tests.sh" --verbose second
if expect_status 0 \
    && expect_contains "$output" "All 1 cases passed." "the output" \
    && expect_contains "$output" "spoken" "the output" \
    && expect_absent "$output" "the first case" "the output"; then
    pass
fi

# A name it does not know must not be read as none, which is all of them.
for unknown in third "" support "first second"; do
    run_script "run-script-tests refuses '$unknown', which it has no file for" \
        "$suite/Scripts/run-script-tests.sh" first "$unknown"
    if expect_status 64 \
        && expect_contains "$output" "no file for '$unknown'" "the error" \
        && expect_absent "$output" "the first case" "the output"; then
        pass
    fi
done

run_script "run-script-tests refuses an unknown option" "$suite/Scripts/run-script-tests.sh" first --quiet
if expect_status 2 \
    && expect_contains "$output" "unknown option '--quiet'" "the error" \
    && expect_absent "$output" "the first case" "the output"; then
    pass
fi

# Four ways a file can be wrong, each beside one that is not. The one that is
# killed clears its own folder first, since nothing runs after that.
while IFS='|' read -r what body reason; do
    write_file second "$body"
    run_script "run-script-tests fails a file that $what" "$suite/Scripts/run-script-tests.sh"
    if expect_status 1 \
        && expect_contains "$(tr -s ' ' <<< "$output")" " second $reason" "the count" \
        && expect_contains "$output" "cases passed. These files did not: second" "the error"; then
        pass
    fi
done <<'FILES'
has a failed case|run_script "a case" false; if expect_status 0; then pass; fi|0 1 failed
stops before its end|run_script "a case" true; pass; false; pass|1 1 failed
is killed|rm -rf "$work"; kill -9 $$|0 stopped before its end
runs no case|true|0 ran no case
FILES
