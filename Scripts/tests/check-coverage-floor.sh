#!/usr/bin/env bash

source "$(dirname "${BASH_SOURCE[0]}")/support.sh"

# What is asserted is the decision made about a report: which target it
# measured, what it publishes, and when it says no.
coverage_gate="$repository_root/Scripts/check-coverage-floor.sh"
gate_work="$work/gates"
mkdir -p "$gate_work"

# One target in the shape `xccov --report --json` writes: a file with the stated
# lines, and beside it the untested screen of 400 that one-screen.txt leaves out.
write_coverage() {
    local path="$1" name="$2" covered="$3" executable="$4"
    printf '{"targets":[{"name":"%s","coveredLines":%s,"executableLines":%s,"files":[%s,%s]}]}\n' \
        "$name" "$covered" "$(( executable + 400 ))" \
        "{\"path\":\"/work/OpenHikes/Recording/HikeRecorder.swift\",\"coveredLines\":$covered,\"executableLines\":$executable}" \
        '{"path":"/work/OpenHikes/Settings/SettingsView.swift","coveredLines":0,"executableLines":400}' \
        > "$path"
}
echo OpenHikes/Settings/SettingsView.swift > "$gate_work/one-screen.txt"

run_coverage_excluding() {
    local description="$1" report="$2" list="$3" floor="${4:-80.0}"
    run_script "$description" env \
        COVERAGE_TARGET=OpenHikes.app \
        COVERAGE_FLOOR="$floor" \
        COVERAGE_SELECTION=OpenHikesTests \
        COVERAGE_EXCLUSIONS="$list" \
        "$coverage_gate" "$report"
}

run_coverage() {
    run_coverage_excluding "$1" "$2" "$gate_work/one-screen.txt" 55.0
}

write_coverage "$gate_work/above.json" OpenHikes.app 5742 10000
run_coverage "check-coverage-floor publishes what it measured over which selection" \
    "$gate_work/above.json"
check 0 \
    output+ '`OpenHikes.app` line coverage **57.42%**, at or above the 55.00% floor (5742/10000 lines), measured over `OpenHikesTests`.'

# The floor is a floor. Equal to it is not under it.
write_coverage "$gate_work/exact.json" OpenHikes.app 110 200
run_coverage "check-coverage-floor passes coverage exactly at the floor" \
    "$gate_work/exact.json"
check 0 output+ "at or above"

# The measured number is printed beside the failure, not instead of it.
write_coverage "$gate_work/under.json" OpenHikes.app 5499 10000
run_coverage "check-coverage-floor fails under the floor and still says what it measured" \
    "$gate_work/under.json"
check 1 \
    output+ "below the 55.00% floor" \
    output+ "::error::Coverage fell to 54.99%" \
    output+ ".github/workflows/ci.yml"

# A report with no such target is not zero coverage — it is a report about
# something else, and the names it did carry are what say which.
write_coverage "$gate_work/renamed.json" OpenHikesShared 90 100
run_coverage "check-coverage-floor does not read a renamed target as a fall" \
    "$gate_work/renamed.json"
check 1 \
    output+ "saw OpenHikesShared" \
    output- "line coverage **"

printf '{"targets":[]}\n' > "$gate_work/uninstrumented.json"
run_coverage "check-coverage-floor says it saw nothing on an uninstrumented build" \
    "$gate_work/uninstrumented.json"
check 1 output+ "saw nothing"

# Only when there is a job summary to write to.
current="check-coverage-floor writes its line to the job summary"
summary_file="$gate_work/summary.md"
: > "$summary_file"
status=0
output="$(PATH="$stub_bin:/usr/bin:/bin:/usr/sbin:/sbin" env \
    COVERAGE_TARGET=OpenHikes.app COVERAGE_FLOOR=55.0 COVERAGE_SELECTION=OpenHikesTests \
    COVERAGE_EXCLUSIONS="$gate_work/one-screen.txt" GITHUB_STEP_SUMMARY="$summary_file" \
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

# Blank lines and comments are stripped, because the list argues its entries.
cat > "$gate_work/exclusions.txt" <<'FIXTURE'
# The screens only the UI suite evaluates.

OpenHikes/Settings/SettingsView.swift

OpenHikes/Hikes/HikeRow.swift
FIXTURE

run_coverage_excluding "check-coverage-floor measures what is left after the exclusions" \
    "$gate_work/files.json" "$gate_work/exclusions.txt"
check 0 \
    output+ 'line coverage **83.33%**, at or above the 80.00% floor (500/600 lines)' \
    output+ 'Excludes 2 view files and the 500 lines in them; the whole target reads **45.45%** (500/1100).'

# The floor is about the filtered number.
run_coverage_excluding "check-coverage-floor still fails on a fall in what it does measure" \
    "$gate_work/files.json" "$gate_work/exclusions.txt" 90.0
check 1 output+ "::error::Coverage fell to 83.33%"

# A path naming no file is the list rotting into an exemption nobody granted.
cat > "$gate_work/stale.txt" <<'FIXTURE'
OpenHikes/Settings/SettingsView.swift
OpenHikes/Settings/SettingsScreen.swift
FIXTURE
run_coverage_excluding "check-coverage-floor refuses an exclusion that matches nothing" \
    "$gate_work/files.json" "$gate_work/stale.txt"
check 1 \
    output+ "OpenHikes/Settings/SettingsScreen.swift" \
    output- "OpenHikes/Settings/SettingsView.swift"

# Without the per-file breakdown a report cannot be filtered, and measuring it
# whole would be a pass at the wrong number.
printf '{"targets":[{"name":"OpenHikes.app","lineCoverage":0.9,"coveredLines":90,"executableLines":100}]}\n' \
    > "$gate_work/no-files.json"
run_coverage "check-coverage-floor refuses to filter a report with no files" "$gate_work/no-files.json"
check 1 \
    output+ "no per-file breakdown" \
    output- "line coverage **"

run_coverage_excluding "check-coverage-floor says so when the exclusion list is missing" \
    "$gate_work/files.json" "$gate_work/never-written.txt"
check 2 output+ "No exclusion list at"

# The floor here is one the whole target clears, which without a list would be a
# pass at the wrong number.
run_coverage_excluding "check-coverage-floor refuses an empty COVERAGE_EXCLUSIONS" \
    "$gate_work/files.json" "" 45.0
check 1 \
    output+ "COVERAGE_EXCLUSIONS is not set" \
    output- "line coverage **"

run_script "check-coverage-floor needs COVERAGE_EXCLUSIONS" env -u COVERAGE_EXCLUSIONS \
    COVERAGE_TARGET=OpenHikes.app COVERAGE_FLOOR=45.0 COVERAGE_SELECTION=OpenHikesTests \
    "$coverage_gate" "$gate_work/files.json"
check 1 \
    output+ "COVERAGE_EXCLUSIONS is not set" \
    output- "line coverage **"
