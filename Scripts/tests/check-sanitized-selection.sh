#!/usr/bin/env bash

source "$(dirname "${BASH_SOURCE[0]}")/support.sh"

# `xcodebuild` drops an `-only-testing:` identifier that resolves to nothing
# without a warning and still exits 0, so this gate counts what the result
# bundle says ran, and fails in both directions.
selection_gate="$repository_root/Scripts/check-sanitized-selection.sh"

gate_work="$work/gates"
mkdir -p "$gate_work"

# Two suites and three tests, nested under a plan and a bundle the way
# `xcresulttool get test-results tests` nests them.
cat > "$gate_work/nested.json" <<'FIXTURE'
{"testNodes":[{"nodeType":"Test Plan","name":"OpenHikes","children":[
  {"nodeType":"Unit test bundle","name":"OpenHikesTests.xctest","children":[
    {"nodeType":"Test Suite","name":"TileCacheTests","children":[
      {"nodeType":"Test Case","name":"testTrimKeepsClaimedTiles()"},
      {"nodeType":"Test Case","name":"testTrimRemovesOrphans()"}]},
    {"nodeType":"Test Suite","name":"HikeStoreTests","children":[
      {"nodeType":"Test Case","name":"testSaveIsAtomic()"}]}]}]}]}
FIXTURE

# Two suites in different bundles are allowed to share a name, and counting
# them as one would hide exactly the disappearance this gate is for.
cat > "$gate_work/shared-name.json" <<'FIXTURE'
{"testNodes":[
  {"nodeType":"Unit test bundle","name":"OpenHikesTests.xctest","children":[
    {"nodeType":"Test Suite","name":"StoreTests","children":[
      {"nodeType":"Test Case","name":"testSaves()"}]}]},
  {"nodeType":"Unit test bundle","name":"OpenWidgetTests.xctest","children":[
    {"nodeType":"Test Suite","name":"StoreTests","children":[
      {"nodeType":"Test Case","name":"testReads()"}]}]}]}
FIXTURE

run_selection() {
    local description="$1" results="$2" suites="$3" floor="$4"
    run_script "$description" env \
        EXPECTED_SUITES="$suites" TEST_FLOOR="$floor" \
        "$selection_gate" "$results"
}

run_selection "check-sanitized-selection counts suites and tests wherever they nest" \
    "$gate_work/nested.json" 2 3
if expect_status 0 \
    && expect_contains "$output" "**3 tests**" "the published line" \
    && expect_contains "$output" "**2 suites**" "the published line"; then
    pass
fi

run_selection "check-sanitized-selection counts two suites sharing a name as two" \
    "$gate_work/shared-name.json" 2 2
if expect_status 0 \
    && expect_contains "$output" "**2 suites**" "the published line" \
    && expect_contains "$output" "OpenHikesTests.xctest/StoreTests" "the listed suites" \
    && expect_contains "$output" "OpenWidgetTests.xctest/StoreTests" "the listed suites"; then
    pass
fi

# A fall means an identifier stopped matching and its suite was skipped
# without a word.
run_selection "check-sanitized-selection fails a suite that stopped resolving" \
    "$gate_work/nested.json" 3 3
if expect_status 1 && expect_contains "$output" "fell to 2" "the annotation"; then
    pass
fi

# A rise means the list grew and the pin did not, and the next fall would be
# measured against a stale number.
run_selection "check-sanitized-selection fails a suite added without the pin" \
    "$gate_work/nested.json" 1 3
if expect_status 1 && expect_contains "$output" "rose to 2" "the annotation"; then
    pass
fi

# Tests are a floor: a suite gaining one must not turn the build red.
run_selection "check-sanitized-selection lets the test count rise above its floor" \
    "$gate_work/nested.json" 2 2
if expect_status 0; then
    pass
fi

run_selection "check-sanitized-selection fails a suite emptied out under a name that resolves" \
    "$gate_work/nested.json" 2 9
if expect_status 1 && expect_contains "$output" "Only 3 tests ran" "the annotation"; then
    pass
fi

# Both are reported when both are wrong.
printf '{"testNodes":[]}\n' > "$gate_work/nothing-ran.json"
run_selection "check-sanitized-selection reports both pins when a run broke both" \
    "$gate_work/nothing-ran.json" 2 3
if expect_status 1 \
    && expect_contains "$output" "fell to 0" "the annotation" \
    && expect_contains "$output" "Only 0 tests ran" "the annotation"; then
    pass
fi
