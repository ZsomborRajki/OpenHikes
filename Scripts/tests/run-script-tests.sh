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
check 0 \
    output+ "All 1 cases passed." \
    output+ "spoken" \
    output- "the first case"

# A name it does not know must not be read as none, which is all of them.
for unknown in third "" support "first second"; do
    run_script "run-script-tests refuses '$unknown', which it has no file for" \
        "$suite/Scripts/run-script-tests.sh" first "$unknown"
    check 64 \
        output+ "no file for '$unknown'" \
        output- "the first case"
done

run_script "run-script-tests refuses an unknown option" "$suite/Scripts/run-script-tests.sh" first --quiet
check 2 \
    output+ "unknown option '--quiet'" \
    output- "the first case"

# Four ways a file can be wrong, each beside one that is not. The first fails
# once for each thing `check` asks. The one that is killed clears its own folder
# first, since nothing runs after that.
while IFS='|' read -r what body reason; do
    write_file second "$body"
    run_script "run-script-tests fails a file that $what" "$suite/Scripts/run-script-tests.sh"
    if expect_status 1 \
        && expect_contains "$(tr -s ' ' <<< "$output")" " second $reason" "the count" \
        && expect_contains "$output" "cases passed. These files did not: second" "the error"; then
        pass
    fi
done <<'FILES'
has a failed case|run_script "a case" bash -c 'echo said; echo called > "$STUB_CALL_LOG"'; check 1; check 0 output+ called; check 0 output- said; check 0 calls+ said; check 0 calls- called; check 0 outputs+ said|0 6 failed
stops before its end|run_script "a case" true; pass; check 0 output+; pass|1 1 failed
is killed|rm -rf "$work"; kill -9 $$|0 stopped before its end
runs no case|true|0 ran no case
FILES
