#!/usr/bin/env bash

source "$(dirname "${BASH_SOURCE[0]}")/support.sh"

cancel_runs="$repository_root/Scripts/cancel-branch-runs.sh"
cancel_branch="fix/weather-badge-under-area-search"

# What `gh run list` prints for a branch whose pull request has just merged: a
# run still waiting for a macOS runner, one already building, and the pass that
# reported the pull request green.
cat > "$work/gh-runs-merged.tsv" <<'EOF'
41017637698	queued	pull_request	2026-10-29T21:40:12Z	CI
41017637709	in_progress	pull_request	2026-10-29T21:40:12Z	CodeQL
41017600000	completed	pull_request	2026-10-29T21:02:51Z	CI
EOF

: > "$work/gh-runs-none.tsv"

STUB_GH_RUNS="$work/gh-runs-merged.tsv" \
    run_script "cancel-branch-runs takes down the queued and the building work" \
        "$cancel_runs" --branch "$cancel_branch"
if expect_status 0 \
    && expect_contains "$calls" "repo view --json" "the recorded calls" \
    && expect_contains "$calls" "run cancel 41017637698" "the recorded calls" \
    && expect_contains "$calls" "run cancel 41017637709" "the recorded calls" \
    && expect_absent "$calls" "run cancel 41017600000" "the recorded calls" \
    && expect_contains "$output" "Cancelled CI run 41017637698" "the report" \
    && expect_contains "$calls" "--branch $cancel_branch" "the recorded calls"; then
    pass
fi

# A queued run on the default branch is the only thing that will say whether
# that commit compiles.
STUB_GH_RUNS="$work/gh-runs-merged.tsv" \
    run_script "cancel-branch-runs refuses the default branch" \
        "$cancel_runs" --branch main
if expect_status 2 \
    && expect_contains "$output" "default branch" "the error" \
    && expect_absent "$calls" "run list" "the recorded calls" \
    && expect_absent "$calls" "run cancel" "the recorded calls"; then
    pass
fi

# A default branch that is not called main is still the default branch.
STUB_GH_DEFAULT_BRANCH=trunk STUB_GH_RUNS="$work/gh-runs-merged.tsv" \
    run_script "cancel-branch-runs refuses whatever the default branch is called" \
        "$cancel_runs" --branch trunk
if expect_status 2 \
    && expect_contains "$output" "default branch" "the error" \
    && expect_absent "$calls" "run cancel" "the recorded calls"; then
    pass
fi

STUB_GH_RUNS="$work/gh-runs-none.tsv" \
    run_script "cancel-branch-runs says so when nothing was left to cancel" \
        "$cancel_runs" --branch "$cancel_branch"
if expect_status 0 \
    && expect_contains "$output" "Nothing was left to cancel" "the report" \
    && expect_absent "$calls" "run cancel" "the recorded calls"; then
    pass
fi

# What it lists when a closed pull request's cleanup is the caller: that run
# carries the pull request's head branch, so it is on the list, newest and in
# progress. (A `delete` event's run carries the default branch, so it is never
# listed; when it is the caller, it is this run that it finds, waiting.)
cat > "$work/gh-runs-cleanup.tsv" <<'EOF'
101	in_progress	pull_request	2026-10-30T07:41:01Z	Cancel superseded runs
100	queued	pull_request	2026-10-30T07:12:40Z	CI
99	in_progress	pull_request	2026-10-30T07:12:40Z	CodeQL
EOF

# Cancelled first, the cleanup would be stopped before it sent the cancels
# behind it, and a merge that keeps its branch has no `delete` to send them.
STUB_GH_RUNS="$work/gh-runs-cleanup.tsv" \
    run_script "cancel-branch-runs spares the workflow that calls it" \
        "$cancel_runs" --branch "$cancel_branch" \
        --spare-workflow "Cancel superseded runs"
if expect_status 0 \
    && expect_absent "$calls" "run cancel 101" "the recorded calls" \
    && expect_contains "$calls" "run cancel 100" "the recorded calls" \
    && expect_contains "$calls" "run cancel 99" "the recorded calls"; then
    pass
fi

run_script "cancel-branch-runs needs a value with --spare-workflow" \
    "$cancel_runs" --branch "$cancel_branch" --spare-workflow
if expect_status 2 \
    && expect_contains "$output" "Missing value" "the error" \
    && expect_absent "$calls" "gh" "the recorded calls"; then
    pass
fi

# A release is somebody's deliberate request, so merging its branch must not
# take it down. A reopened pull request's checks start after the close and carry
# the same branch.
cat > "$work/gh-runs-kept.tsv" <<'EOF'
300	queued	pull_request	2026-10-30T08:00:05Z	CI
299	in_progress	workflow_dispatch	2026-10-30T07:30:00Z	TestFlight
298	queued	pull_request	2026-10-30T07:12:40Z	CI
EOF

STUB_GH_RUNS="$work/gh-runs-kept.tsv" \
    run_script "cancel-branch-runs leaves a dispatched run and a reopened pull request's alone" \
        "$cancel_runs" --branch "$cancel_branch" \
        --created-before 2026-10-30T07:59:58Z
if expect_status 0 \
    && expect_absent "$calls" "run cancel 300" "the recorded calls" \
    && expect_absent "$calls" "run cancel 299" "the recorded calls" \
    && expect_contains "$calls" "run cancel 298" "the recorded calls"; then
    pass
fi

run_script "cancel-branch-runs rejects a time that is not GitHub's spelling" \
    "$cancel_runs" --branch "$cancel_branch" --created-before "30 Oct 2026 08:00"
if expect_status 2 \
    && expect_contains "$output" "UTC time" "the error" \
    && expect_absent "$calls" "gh" "the recorded calls"; then
    pass
fi

# --repo has to reach `gh repo view` by name, because that subcommand ignores
# GH_REPO and would read the checkout's own default branch.
STUB_GH_RUNS="$work/gh-runs-none.tsv" \
    run_script "cancel-branch-runs reads the default branch of the repository it is given" \
        "$cancel_runs" --branch "$cancel_branch" --repo octo/elsewhere
if expect_status 0 \
    && expect_contains "$calls" "repo view octo/elsewhere --json" "the recorded calls"; then
    pass
fi

# A run can finish between the listing and the cancel. gh words the API's 409
# without its code, and that sentence is not a failure.
STUB_GH_RUNS="$work/gh-runs-merged.tsv" STUB_GH_CONFLICT=41017637709 \
    STUB_GH_COMPLETED=41017637709 \
    run_script "cancel-branch-runs reads gh's 409 as the run having finished under it" \
        "$cancel_runs" --branch "$cancel_branch"
if expect_status 0 \
    && expect_contains "$output" "had already finished" "the report" \
    && expect_contains "$output" "Cancelled CI run 41017637698" "the report"; then
    pass
fi

# The first cleanup's cancel can still be tearing a run down when the second
# reaches it: answered the same way, though it reads in progress.
STUB_GH_RUNS="$work/gh-runs-merged.tsv" STUB_GH_CONFLICT=41017637709 \
    run_script "cancel-branch-runs reads gh's 409 on a run still stopping as nothing to do" \
        "$cancel_runs" --branch "$cancel_branch"
if expect_status 0 \
    && expect_contains "$output" "had already finished" "the report"; then
    pass
fi

# Should gh ever word that answer differently, the run's own status still says
# it finished.
STUB_GH_RUNS="$work/gh-runs-merged.tsv" STUB_GH_CANCEL_REFUSES=41017637709 \
    STUB_GH_COMPLETED=41017637709 \
    run_script "cancel-branch-runs reads a failed cancel of a completed run as finished" \
        "$cancel_runs" --branch "$cancel_branch"
if expect_status 0 \
    && expect_contains "$calls" "run view 41017637709" "the recorded calls" \
    && expect_contains "$output" "had already finished" "the report"; then
    pass
fi

# Anything else a cancel reports is a refusal, and the queue is still full.
STUB_GH_RUNS="$work/gh-runs-merged.tsv" STUB_GH_CANCEL_REFUSES=41017637698 \
    run_script "cancel-branch-runs fails on a refused cancel" \
        "$cancel_runs" --branch "$cancel_branch"
if expect_status 1 \
    && expect_contains "$output" "403" "the error" \
    && expect_contains "$calls" "run view 41017637698" "the recorded calls" \
    && expect_contains "$calls" "run cancel 41017637709" "the recorded calls"; then
    pass
fi

STUB_GH_RUNS="$work/gh-runs-merged.tsv" \
    run_script "cancel-branch-runs cancels nothing on a dry run" \
        "$cancel_runs" --branch "$cancel_branch" --dry-run
if expect_status 0 \
    && expect_contains "$output" "Would cancel CI run 41017637698" "the report" \
    && expect_absent "$calls" "run cancel" "the recorded calls"; then
    pass
fi

run_script "cancel-branch-runs needs a branch" "$cancel_runs"
if expect_status 2 \
    && expect_contains "$output" "no branch given" "the error" \
    && expect_absent "$calls" "gh" "the recorded calls"; then
    pass
fi

run_script "cancel-branch-runs needs a value with --branch" "$cancel_runs" --branch
if expect_status 2 \
    && expect_contains "$output" "Missing value" "the error" \
    && expect_absent "$calls" "gh" "the recorded calls"; then
    pass
fi

run_script "cancel-branch-runs rejects an option it does not understand" \
    "$cancel_runs" --branch "$cancel_branch" --force
if expect_status 2 \
    && expect_contains "$output" "unknown option" "the error" \
    && expect_absent "$calls" "gh" "the recorded calls"; then
    pass
fi

run_script "cancel-branch-runs rejects a limit that is not a count" \
    "$cancel_runs" --branch "$cancel_branch" --limit none
if expect_status 2 \
    && expect_contains "$output" "positive whole number" "the error" \
    && expect_absent "$calls" "gh" "the recorded calls"; then
    pass
fi
