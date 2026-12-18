#!/usr/bin/env bash
#
# Decides whether a pull request changed anything but documentation.
#
# Reads the pull request's changed paths, one per line, on standard input, and
# prints `code=true` or `code=false` for the workflow's `changes` job to append
# to `$GITHUB_OUTPUT`. Every build and test job in `.github/workflows/ci.yml`
# is skipped on `code=false`, and a skipped job reports success, so the
# mistake this can make is a quiet one: a pattern one character too wide is a
# code pull request whose every check is green without having run.
#
# So the list is an allow-list, and it fails towards running CI. `*.md`,
# `LICENSE` and `docs/` (the pages that forward the old GitHub Pages
# site's addresses, which no target compiles) are documentation; a path nobody
# thought about is code until someone says otherwise, and one code file among
# a hundred prose ones puts the whole run back. No list at all is code too: an
# answer with no files in it is a fetch that went wrong, not a pull request
# that changed nothing.
#
# Each path read as code is named on standard error, so the log says which
# file put the run back. With `GITHUB_STEP_SUMMARY` set, a docs-only answer
# says so on the job summary.
#
# This is a file rather than a heredoc inside the workflow for the reason
# `Scripts/check-coverage-floor.sh` gives, and `Scripts/run-script-tests.sh`
# holds it to both answers.
#
# Exit status:
#   0  an answer was printed
#   2  bad usage

set -euo pipefail

usage() {
    cat <<'EOF'
Usage: Scripts/ci-changed-code.sh < changed-paths.txt

Reads changed paths, one per line, and prints `code=true` unless every one is
documentation (`*.md`, `LICENSE`, or under `docs/`).
EOF
}

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
    usage
    exit 0
fi
if [[ $# -gt 0 ]]; then
    echo "error: unexpected argument '$1'; the paths are read on standard input." >&2
    usage >&2
    exit 2
fi

code=false
seen=0
while IFS= read -r file || [[ -n "$file" ]]; do
    [[ -n "$file" ]] || continue
    seen=$(( seen + 1 ))
    case "$file" in
        *.md|LICENSE|docs/*) ;;
        *)
            code=true
            echo "code: $file" >&2
            ;;
    esac
done

if [[ "$seen" == 0 ]]; then
    echo "::warning::No changed files reported; building everything." >&2
    code=true
fi

if [[ "$code" == false && -n "${GITHUB_STEP_SUMMARY:-}" ]]; then
    echo "Documentation only; the build and test jobs will skip." >> "$GITHUB_STEP_SUMMARY"
fi
echo "code=$code"
