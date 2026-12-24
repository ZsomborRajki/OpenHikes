#!/usr/bin/env bash

source "$(dirname "${BASH_SOURCE[0]}")/support.sh"

# What is asserted is the decision made about a report: which target it
# measured, what it publishes, and when it says no.
coverage_gate="$repository_root/Scripts/check-coverage-floor.sh"
gate_work="$work/gates"
mkdir -p "$gate_work"

# One target at a stated coverage, in the shape `xccov --report --json` writes.
write_coverage() {
    local path="$1" name="$2" fraction="$3" covered="$4" executable="$5"
    printf '{"targets":[{"name":"%s","lineCoverage":%s,"coveredLines":%s,"executableLines":%s}]}\n' \
        "$name" "$fraction" "$covered" "$executable" > "$path"
}

run_coverage() {
    local description="$1" report="$2" floor="${3:-55.0}"
    run_script "$description" env \
        COVERAGE_TARGET=OpenHikes.app \
        COVERAGE_FLOOR="$floor" \
        COVERAGE_SELECTION=OpenHikesTests \
        "$coverage_gate" "$report"
}

write_coverage "$gate_work/above.json" OpenHikes.app 0.5742 5742 10000
run_coverage "check-coverage-floor publishes what it measured over which selection" \
    "$gate_work/above.json"
if expect_status 0 \
    && expect_contains "$output" \
        '`OpenHikes.app` line coverage **57.42%**, at or above the 55.00% floor (5742/10000 lines), measured over `OpenHikesTests`.' \
        "the published line"; then
    pass
fi

# The floor is a floor. Equal to it is not under it.
write_coverage "$gate_work/exact.json" OpenHikes.app 0.55 110 200
run_coverage "check-coverage-floor passes coverage exactly at the floor" \
    "$gate_work/exact.json"
if expect_status 0 && expect_contains "$output" "at or above" "the published line"; then
    pass
fi

# The measured number is printed beside the failure, not instead of it.
write_coverage "$gate_work/under.json" OpenHikes.app 0.4999 100 200
run_coverage "check-coverage-floor fails under the floor and still says what it measured" \
    "$gate_work/under.json"
if expect_status 1 \
    && expect_contains "$output" "below the 55.00% floor" "the published line" \
    && expect_contains "$output" "::error::Coverage fell to 49.99%" "the annotation" \
    && expect_contains "$output" ".github/workflows/ci.yml" "the annotation"; then
    pass
fi

# A report with no such target is not zero coverage — it is a report about
# something else, and the names it did carry are what say which.
write_coverage "$gate_work/renamed.json" OpenHikesShared 0.9 90 100
run_coverage "check-coverage-floor does not read a renamed target as a fall" \
    "$gate_work/renamed.json"
if expect_status 1 \
    && expect_contains "$output" "saw OpenHikesShared" "the annotation" \
    && expect_absent "$output" "line coverage **" "the output"; then
    pass
fi

printf '{"targets":[]}\n' > "$gate_work/uninstrumented.json"
run_coverage "check-coverage-floor says it saw nothing on an uninstrumented build" \
    "$gate_work/uninstrumented.json"
if expect_status 1 && expect_contains "$output" "saw nothing" "the annotation"; then
    pass
fi

# Only when there is a job summary to write to.
current="check-coverage-floor writes its line to the job summary"
summary_file="$gate_work/summary.md"
: > "$summary_file"
status=0
output="$(PATH="$stub_bin:/usr/bin:/bin:/usr/sbin:/sbin" env \
    COVERAGE_TARGET=OpenHikes.app COVERAGE_FLOOR=55.0 COVERAGE_SELECTION=OpenHikesTests \
    GITHUB_STEP_SUMMARY="$summary_file" \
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

run_coverage_excluding() {
    local description="$1" report="$2" list="$3" floor="${4:-80.0}"
    run_script "$description" env \
        COVERAGE_TARGET=OpenHikes.app \
        COVERAGE_FLOOR="$floor" \
        COVERAGE_SELECTION=OpenHikesTests \
        COVERAGE_EXCLUSIONS="$list" \
        "$coverage_gate" "$report"
}

# Blank lines and comments are stripped, because the list argues its entries.
cat > "$gate_work/exclusions.txt" <<'FIXTURE'
# The screens only the UI suite evaluates.

OpenHikes/Settings/SettingsView.swift

OpenHikes/Hikes/HikeRow.swift
FIXTURE

run_coverage_excluding "check-coverage-floor measures what is left after the exclusions" \
    "$gate_work/files.json" "$gate_work/exclusions.txt"
if expect_status 0 \
    && expect_contains "$output" \
        'line coverage **83.33%**, at or above the 80.00% floor (500/600 lines)' \
        "the gated number" \
    && expect_contains "$output" \
        'Excludes 2 view files and the 500 lines in them; the whole target reads **45.45%** (500/1100).' \
        "the whole-target figure"; then
    pass
fi

# The floor is about the filtered number.
run_coverage_excluding "check-coverage-floor still fails on a fall in what it does measure" \
    "$gate_work/files.json" "$gate_work/exclusions.txt" 90.0
if expect_status 1 \
    && expect_contains "$output" "::error::Coverage fell to 83.33%" "the annotation"; then
    pass
fi

# A path naming no file is the list rotting into an exemption nobody granted.
cat > "$gate_work/stale.txt" <<'FIXTURE'
OpenHikes/Settings/SettingsView.swift
OpenHikes/Settings/SettingsScreen.swift
FIXTURE
run_coverage_excluding "check-coverage-floor refuses an exclusion that matches nothing" \
    "$gate_work/files.json" "$gate_work/stale.txt"
if expect_status 1 \
    && expect_contains "$output" "OpenHikes/Settings/SettingsScreen.swift" "the annotation" \
    && expect_absent "$output" "OpenHikes/Settings/SettingsView.swift" "the annotation"; then
    pass
fi

# Without the per-file breakdown a report cannot be filtered, and measuring it
# whole would be a pass at the wrong number.
run_coverage_excluding "check-coverage-floor refuses to filter a report with no files" \
    "$gate_work/above.json" "$gate_work/exclusions.txt"
if expect_status 1 && expect_contains "$output" "no per-file breakdown" "the annotation"; then
    pass
fi

run_coverage_excluding "check-coverage-floor says so when the exclusion list is missing" \
    "$gate_work/files.json" "$gate_work/never-written.txt"
if expect_status 2 && expect_contains "$output" "No exclusion list at" "the annotation"; then
    pass
fi

run_coverage "check-coverage-floor measures the whole target when nothing is excluded" \
    "$gate_work/files.json" 45.0
if expect_status 0 \
    && expect_contains "$output" "line coverage **45.45%**" "the published line" \
    && expect_absent "$output" "Excludes" "the published line"; then
    pass
fi
