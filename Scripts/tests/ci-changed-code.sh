#!/usr/bin/env bash

source "$(dirname "${BASH_SOURCE[0]}")/support.sh"

# A job skipped on `false` reports success, so every path nobody thought about
# has to start everything.
changed_code="$repository_root/Scripts/ci-changed-code.sh"
filter_work="$work/change-filter"
mkdir -p "$filter_work"
all_jobs="quality debug-build unit-tests accessibility-ui-tests archive thread-sanitizer"

run_filter() {
    local description="$1" paths="$2"
    printf '%s' "$paths" > "$filter_work/paths.txt"
    : > "$filter_work/summary.md"
    run_script "$description" env GITHUB_STEP_SUMMARY="$filter_work/summary.md" \
        "$changed_code" < "$filter_work/paths.txt"
}

# Takes the jobs that have to start, and holds every other one to `false`.
expect_jobs() {
    local expected=" $* " job answer
    for job in $all_jobs; do
        answer=false
        [[ "$expected" != *" $job "* ]] || answer=true
        if ! grep -qxF -- "$job=$answer" <<< "$output"; then
            fail "$job is not $answer" "$output"
            return 1
        fi
    done
}

run_filter "ci-changed-code starts nothing for prose and the published site" \
    $'README.md\ndocs/x.html\nLICENSE\n'
if expect_status 0 && expect_jobs \
    && expect_contains "$(cat "$filter_work/summary.md")" "\`archive\`" "the job summary"; then
    pass
fi

run_filter "ci-changed-code starts everything for one app file among prose, and names it" \
    $'README.md\nOpenHikes/App/OpenHikesApp.swift\ndocs/x.html\n'
if expect_status 0 && expect_jobs $all_jobs \
    && expect_contains "$output" "OpenHikes/App/OpenHikesApp.swift: quality" "the log" \
    && expect_absent "$output" "README.md:" "the log" \
    && [[ ! -s "$filter_work/summary.md" ]]; then
    pass
fi

# Each of these alone, because one that was wrongly spared would hide behind
# another that was not.
while IFS= read -r unspared; do
    run_filter "ci-changed-code starts everything for $unspared" "$unspared"
    if expect_status 0 && expect_jobs $all_jobs; then
        pass
    fi
done <<'PATHS'
docs.swift
docsite/a.swift
LICENSE.swift
README.md.orig
a-path/nobody.thought-about
.github/workflows/ci.yml
.github/workflows/a-new-one.yml
.github/actions/verify-xcode/action.yml
.swiftlint.yml
OpenHikes.xctestplan
OpenHikes.xcodeproj/project.pbxproj
OpenHikes.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved
OpenHikesData/Package.swift
OpenHikesShared/Package.resolved
OpenHikesShared/Sources/OpenHikesShared/A.swift
OpenHikesTestsSupport/A.swift
OpenWidget/A.swift
Scripts/ci-changed-code.sh
Scripts/a-new-script.sh
Scripts/lib/args.sh
Scripts/lib/simulator.sh
Scripts/lib/vector-extras.yml
PATHS

# What each path that is spared something starts, whole.
while IFS='|' read -r spared expected; do
    run_filter "ci-changed-code starts only what $spared can affect" "$spared"
    # shellcheck disable=SC2086
    if expect_status 0 && expect_jobs $expected; then
        pass
    fi
done <<'PATHS'
OpenHikesShared/Tests/OpenHikesSharedTests/A.swift|quality
OpenHikesData/Tests/OpenHikesDataTests/A.swift|quality
OpenHikesTests/Tiles/A.swift|quality debug-build unit-tests thread-sanitizer
OpenWidgetTests/A.swift|quality debug-build unit-tests
OpenHikesUITests/A.swift|quality debug-build accessibility-ui-tests
OpenHikesWatch/A.swift|quality debug-build unit-tests archive
OpenHikesWatchWidgets/A.swift|quality debug-build unit-tests archive
Scripts/check-coverage-floor.sh|quality debug-build unit-tests
Scripts/run-ui-tests.sh|quality debug-build accessibility-ui-tests
Scripts/sync-string-catalogs.sh|quality debug-build
Scripts/check-string-extraction.sh|quality debug-build
Scripts/string-extraction-exclusions.json|quality debug-build
Scripts/check-archive.sh|quality archive
Scripts/sanitized-sources.sh|quality thread-sanitizer
.github/workflows/testflight.yml|quality archive
.github/workflows/codeql.yml|quality
.github/CODEOWNERS|quality
.periphery.yml|quality
Scripts/release-version.sh|quality
Scripts/testflight-export-options.plist|quality
Scripts/run-script-tests.sh|quality
Scripts/tests/run-ui-tests.sh|quality
Scripts/lib/offline-countries/Tool.swift|quality
PATHS

run_filter "ci-changed-code adds up what several files start" \
    $'Scripts/check-archive.sh\nREADME.md\nOpenHikesUITests/A.swift'
if expect_status 0 && expect_jobs quality debug-build accessibility-ui-tests archive; then
    pass
fi

# An answer with no files in it is a fetch that went wrong.
run_filter "ci-changed-code starts everything when no file is listed" $'\n'
if expect_status 0 && expect_jobs $all_jobs \
    && expect_contains "$output" "No changed files reported" "the warning"; then
    pass
fi

# GitHub stops listing there, so what it left out is unknown.
run_filter "ci-changed-code starts everything for a list that may have been cut short" \
    "$(yes README.md | head -n 3000)"
if expect_status 0 && expect_jobs $all_jobs \
    && expect_contains "$output" "GitHub lists no more than 3000" "the warning"; then
    pass
fi

run_script "ci-changed-code --everything starts every job without a list" \
    "$changed_code" --everything < /dev/null
if expect_status 0 && expect_jobs $all_jobs \
    && expect_absent "$output" "No changed files" "the output"; then
    pass
fi

# The filter against the workflow and the tests it speaks for, so that neither
# can move away from it: every job has an answer, every script a job runs
# starts that job, with whatever that script runs, sources or reads in turn,
# and so does every file under Scripts that a hosted test reads. A step that uses
# one of the repository's own actions runs what that action's file names. Each
# line is `<job>|<path>`.
workflow="$repository_root/.github/workflows/ci.yml"
wanted="$(
    awk '
        /^jobs:/ { jobs = 1; next }
        jobs && /^  [a-z][a-z-]*:$/ { job = $1; sub(/:/, "", job); next }
        job == "" || job == "changes" || /^ *#/ { next }
        {
            line = $0
            while (match(line, /(Scripts|\.github)\/[A-Za-z0-9_\/.-]+/)) {
                print job "|" substr(line, RSTART, RLENGTH)
                line = substr(line, RSTART + RLENGTH)
            }
        }
    ' "$workflow" | sed -E 's#[|]\.github/actions/[^/]+$#&/action.yml#'
)"
# What a script calls is read as the names of other files under Scripts in it,
# outside its comments, which can only find a call too many. `quality` starts
# for them all, and its own script is Scripts/run-script-tests.sh, whose files
# under Scripts/tests name every other. Such a file has its script's own name, so
# it is looked for with its folder. Each line is `<path> <name looked for>`.
hosted_reads="$(grep -rlE '"Scripts[/"]' "$repository_root/OpenHikesTests" "$repository_root/OpenWidgetTests" \
    | tr '\n' '\0' | xargs -0 cat)"
script_files="$(cd "$repository_root" && find Scripts -type f ! -name '.*' | sort \
    | sed -E -e 's|^Scripts/(tests/.*)$|& \1|' -e t -e 's|^.*/([^/]*)$|& \1|')"
# A hosted test can build a path a piece at a time, so one that names the folder
# reads every file there whose name is in it.
while read -r file name; do
    ! grep -qF -- "$name" <<< "$hosted_reads" || wanted+=$'\n'"unit-tests|$file"
done <<< "$script_files"
wanted="$(grep -v '^quality|' <<< "$wanted" | sort -u)"
unread="$wanted"
while [[ -n "$unread" ]]; do
    called=""
    while IFS='|' read -r job path; do
        [[ "$path" =~ ^Scripts/.*\.(sh|swift)$ || "$path" == .github/actions/* ]] || continue
        text="$(grep -vE '^[[:space:]]*(#|//)' "$repository_root/$path" || true)"
        while read -r file name; do
            [[ "$file" == "$path" || "$text" != *"$name"* ]] || called+="$job|$file"$'\n'
        done <<< "$script_files"
    done <<< "$unread"
    unread="$(sort -u <<< "$called" | sed '/^$/d' | grep -vxF -- "$wanted" || true)"
    [[ -z "$unread" ]] || wanted+=$'\n'"$unread"
done
current="ci-changed-code starts a job for every script it runs, whatever that calls, and every file its tests read"
unanswered=""
missing=""
while IFS='|' read -r job path; do
    [[ -f "$repository_root/$path" ]] || missing+="$job runs $path"$'\n'
    answers="$(printf '%s\n' "$path" | "$changed_code" 2> /dev/null)"
    grep -qxF -- "$job=true" <<< "$answers" || unanswered+="$job is not started by $path"$'\n'
done < <(sort -u <<< "$wanted")
[[ "$verbose" == false ]] || printf '%s\n' "$wanted"
if [[ "$(sort -u <<< "$wanted" | wc -l)" -lt 10 ]]; then
    fail "found hardly any script in the workflow" "$wanted"
elif [[ -n "$missing" ]]; then
    fail "a job runs a file that is not there" "$missing"
elif ! grep -qxF -- "unit-tests|Scripts/lib/simulator.sh" <<< "$wanted"; then
    # That job runs it through an action alone.
    fail "did not read what the workflow's own actions run" "$wanted"
elif [[ -n "$unanswered" ]]; then
    fail "a job can be skipped by a change to what it runs" "$unanswered"
else
    pass
fi

current="ci-changed-code answers for every job of the workflow"
workflow_jobs="$(awk '/^jobs:/ { jobs = 1; next } jobs && /^  [a-z][a-z-]*:$/ { sub(/:/, "", $1); print $1 }' "$workflow" \
    | grep -vx changes | sort)"
answered_jobs="$("$changed_code" --everything | sed 's/=.*//' | sort)"
unread_jobs=""
for job in $workflow_jobs; do
    grep -qF -- "if: needs.changes.outputs.$job == 'true'" "$workflow" \
        && grep -qF -- "$job: \${{ steps.filter.outputs.$job }}" "$workflow" \
        || unread_jobs+=" $job"
done
if [[ "$workflow_jobs" != "$answered_jobs" ]]; then
    fail "the workflow's jobs and the answers differ" "$(diff <(echo "$workflow_jobs") <(echo "$answered_jobs") || true)"
elif [[ -n "$unread_jobs" ]]; then
    fail "the workflow does not read the answer for$unread_jobs"
else
    pass
fi
