#!/usr/bin/env bash
#
# Decides which jobs of `.github/workflows/ci.yml` a pull request needs.
#
# Reads the pull request's changed paths, one per line, on standard input, a
# renamed file under both its names, and prints one `<job id>=true|false` line
# a job for the workflow's `changes` job to append to `$GITHUB_OUTPUT`. A job
# is skipped on `false`, and a skipped job reports success, so the mistake this
# can make is a quiet one: a pattern one character too wide is a change whose
# every check is green without having run.
#
# So it fails towards running CI. `starts` below names the paths that some job
# cannot be affected by, each with its reason, and every path it does not name
# starts everything, as does one such path among a hundred others. No list at
# all starts everything too: an answer with no files in it is a fetch that
# went wrong, not a pull request that changed nothing. So does a list as long
# as GitHub ever gives, which may have been cut short.
#
# Each path is named on standard error with the jobs it starts, so the log says
# which file started what. With `GITHUB_STEP_SUMMARY` set, the jobs that are
# skipped are on the job summary.
#
# Scripts/run-script-tests.sh holds it to its answers, and to starting each job
# for every script the workflow has that job run and whatever those call.
#
# Exit status:
#   0  an answer was printed
#   2  bad usage

set -euo pipefail

# The ids of the workflow's jobs, which are the names of the answers.
jobs=(
    quality
    debug-build
    unit-tests
    accessibility-ui-tests
    archive
    thread-sanitizer
)

# GitHub lists no more changed files of a pull request than this.
longest_list=3000

usage() {
    cat <<'EOF'
Usage: Scripts/ci-changed-code.sh < changed-paths.txt
       Scripts/ci-changed-code.sh --everything

Reads changed paths, one per line, and prints `<job id>=true` or
`<job id>=false` for each job of .github/workflows/ci.yml.

Options:
  --everything  Read no paths and start every job
  -h, --help    Show this help
EOF
}

# The jobs a changed path starts, printed in one line. `quality` is spared by
# documentation alone, because it lints and parses every file and runs the
# scripts. The two jobs that test the shared build are named without
# `debug-build`, which is added below.
starts() {
    case "$1" in
        # No target compiles prose, or the pages that forward the old GitHub
        # Pages site's addresses, and no test reads them.
        *.md|LICENSE|docs/*) ;;

        # The other workflows and what only GitHub reads, which no job here
        # does. The archive job holds its Xcode to testflight.yml's.
        .github/workflows/codeql.yml|.github/workflows/dependency-review.yml \
            |.github/workflows/cancel-superseded-runs.yml|.github/ISSUE_TEMPLATE/*|.github/dependabot.yml \
            |.github/CODEOWNERS)
            echo "quality" ;;
        .github/workflows/testflight.yml)
            echo "quality archive" ;;

        # The packages' own suites. `swift test` runs them in `quality`, and
        # the Xcode project builds the packages' libraries without them.
        OpenHikesShared/Tests/*|OpenHikesData/Tests/*)
            echo "quality" ;;

        # A hosted bundle. The archive builds no test target, and the
        # accessibility tests drive the app from a bundle of their own. The
        # thread sanitizer compiles OpenHikesTests alone.
        OpenHikesTests/*)
            echo "quality unit-tests thread-sanitizer" ;;
        OpenWidgetTests/*)
            echo "quality unit-tests" ;;

        # The UI bundle, which no hosted test reads and no other job runs.
        OpenHikesUITests/*)
            echo "quality accessibility-ui-tests" ;;

        # The watch app travels inside the iPhone app and nothing there loads
        # it, so neither the sanitized suites nor an audit of the iPhone's
        # screens can tell. The unit tests stay: they read the watch's string
        # catalogs and Info.plist from the checkout.
        OpenHikesWatch/*|OpenHikesWatchWidgets/*)
            echo "quality debug-build unit-tests archive" ;;

        # What one job runs, itself or through another script. `quality` tests
        # every one of them.
        Scripts/check-coverage-floor.sh|Scripts/coverage-exclusions.txt)
            echo "quality unit-tests" ;;
        Scripts/run-ui-tests.sh)
            echo "quality accessibility-ui-tests" ;;
        Scripts/sync-string-catalogs.sh|Scripts/check-string-extraction.sh|Scripts/string-extraction-exclusions.json)
            echo "quality debug-build" ;;
        Scripts/check-archive.sh)
            echo "quality archive" ;;
        Scripts/run-sanitized-tests.sh|Scripts/check-sanitized-selection.sh|Scripts/sanitized-sources.sh)
            echo "quality thread-sanitizer" ;;

        # Scripts no job but `quality` runs, what only they or testflight.yml
        # read, and the sources of the two tools that are run by hand. The tools
        # compile some of the app's files; the app compiles none of theirs, and
        # no hosted test reads them. The rest of Scripts/lib is not here,
        # because scripts share it and hosted tests read the extras' schema and
        # filter there.
        Scripts/run-script-tests.sh|Scripts/tests/*|Scripts/lint.sh|Scripts/check-resolved-pins.sh \
            |Scripts/cancel-branch-runs.sh|Scripts/carto-points.sh|Scripts/duo-pose.sh \
            |Scripts/install-git-hooks.sh|Scripts/offline-countries.sh|Scripts/periphery.sh|.periphery.yml \
            |Scripts/placeholder-basemaps.sh|Scripts/render-trace.sh|Scripts/screenshots.sh \
            |Scripts/release-version.sh|Scripts/testflight-export-options.plist \
            |Scripts/sim-pool.sh|Scripts/simulate-hike.sh|Scripts/stamp-hike-photos.swift \
            |Scripts/trail-cells.sh|Scripts/vector-archives.sh|Scripts/vector-extras.sh \
            |Scripts/watch-screenshots.sh \
            |Scripts/lib/offline-countries.json|Scripts/lib/offline-countries/*|Scripts/lib/trail-cells/*)
            echo "quality" ;;

        *) echo "${jobs[*]}" ;;
    esac
}

everything=false
while [[ $# -gt 0 ]]; do
    case "$1" in
        --everything)
            everything=true
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "error: unexpected argument '$1'; the paths are read on standard input." >&2
            usage >&2
            exit 2
            ;;
    esac
done

started=" "
seen=0
if [[ "$everything" == false ]]; then
    while IFS= read -r file || [[ -n "$file" ]]; do
        [[ -n "$file" ]] || continue
        seen=$(( seen + 1 ))
        needed="$(starts "$file")"
        case " $needed " in
            *" unit-tests "*|*" accessibility-ui-tests "*)
                # They test what `debug-build` built.
                [[ " $needed " == *" debug-build "* ]] || needed+=" debug-build" ;;
        esac
        [[ -z "$needed" ]] || echo "$file: $needed" >&2
        started+="$needed "
    done

    if [[ "$seen" == 0 ]]; then
        echo "::warning::No changed files reported; running everything." >&2
        everything=true
    elif (( seen >= longest_list )); then
        echo "::warning::$seen changed files reported, and GitHub lists no more than $longest_list; running everything." >&2
        everything=true
    fi
fi

skipped=""
for job in "${jobs[@]}"; do
    if [[ "$everything" == true || "$started" == *" $job "* ]]; then
        echo "$job=true"
    else
        echo "$job=false"
        skipped+="${skipped:+, }\`$job\`"
    fi
done

if [[ -n "$skipped" && -n "${GITHUB_STEP_SUMMARY:-}" ]]; then
    echo "Nothing in this pull request can affect these jobs, so they are skipped: $skipped." \
        >> "$GITHUB_STEP_SUMMARY"
fi
