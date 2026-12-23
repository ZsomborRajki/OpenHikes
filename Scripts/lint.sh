#!/bin/bash
#
# Runs the same SwiftLint the CI `quality` job runs, at the same pinned
# version and with the same flags.
#
# The Xcode build lints too, through SwiftLintBuildToolPlugin, but without
# `--strict`, so it only stops on a violation the configuration marks `error`,
# and a warning would show up for the first time in CI. The version is the
# SwiftLintPlugins pin in the project's Package.resolved, which is the SwiftLint
# that plugin runs. `.github/workflows/ci.yml` asks this script for it
# (`--pinned-version`), so the three cannot drift.
#
# `Scripts/lint.sh --help` prints the options and the exit statuses. A usage
# error has a status of its own, 64, rather than the 2 most of these scripts
# give it, because here 2 means a dirty tree.
#
set -euo pipefail

cd "$(dirname "$0")/.."

usage() {
    cat <<'EOF'
Usage: Scripts/lint.sh [--fix | --pinned-version]

Runs strict SwiftLint over the roots .swiftlint.yml includes, at the
version Package.resolved pins for SwiftLintPlugins. The CI `quality` job runs
this same script, so a clean run here is a clean run there.

Options:
  --fix              Apply the violations SwiftLint can correct, then re-lint
  --pinned-version   Print the pinned version and exit, without linting
  -h, --help         Show this help

Exit status:
  0   clean
  2   SwiftLint ran and found violations
  1   SwiftLint could not run, or did not run against this configuration
  64  the command line was wrong; nothing was linted

The Xcode build lints too, through SwiftLintBuildToolPlugin, but without
--strict — so it only stops a build on a rule configured at error severity.
This script is what a change has to pass.
EOF
}

fix=false
show_help=false
print_pinned=false
# Every argument, not just the first, or a typo rides along with a valid option
# and the run still exits 0.
while [[ $# -gt 0 ]]; do
    case "$1" in
        --fix)
            fix=true
            shift
            ;;
        --pinned-version)
            print_pinned=true
            shift
            ;;
        -h|--help)
            show_help=true
            shift
            ;;
        *)
            echo "error: unknown option '$1'." >&2
            usage >&2
            exit 64
            ;;
    esac
done

# Only honoured once the whole command line has been checked.
if [[ "$show_help" == true ]]; then
    usage
    exit 0
fi
if [[ "$print_pinned" == true && "$fix" == true ]]; then
    echo "error: --pinned-version prints the version and lints nothing; it takes no --fix." >&2
    exit 64
fi

# The SwiftLint the project pins: the version of SwiftLintPlugins, whose
# releases carry SwiftLint's own numbers, in the app's Package.resolved.
# OPENHIKES_SWIFTLINT_RESOLVED names another Package.resolved: the seam
# Scripts/run-script-tests.sh reads a fixture through, which nothing else sets.
resolved="OpenHikes.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
resolved="${OPENHIKES_SWIFTLINT_RESOLVED:-$resolved}"
pinned=""
index=0
while identity="$(/usr/bin/plutil -extract "pins.$index.identity" raw -o - -- "$resolved" 2>/dev/null)"; do
    if [[ "$identity" == swiftlintplugins ]]; then
        pinned="$(/usr/bin/plutil -extract "pins.$index.state.version" raw -o - -- "$resolved" 2>/dev/null || true)"
        break
    fi
    index=$((index + 1))
done
if [[ -z "$pinned" ]]; then
    echo "error: $resolved pins no version of SwiftLintPlugins, and that pin is" >&2
    echo "       the SwiftLint version this lints with." >&2
    exit 1
fi

if [[ "$print_pinned" == true ]]; then
    printf '%s\n' "$pinned"
    exit 0
fi

if ! command -v swiftlint >/dev/null 2>&1; then
    echo "error: swiftlint is not installed. Expected version $pinned." >&2
    echo "       brew install swiftlint, or see the pinned installer in .github/workflows/ci.yml" >&2
    exit 1
fi

installed="$(swiftlint version)"
# The verdict names the version that produced it, never the pin alone, so a
# local pass at another version cannot be read as CI's.
verdict_scope="$installed, --strict"
if [[ "$installed" != "$pinned" ]]; then
    # A warning, not an error: CI installs the pin exactly and decides.
    echo "warning: swiftlint $installed installed, but CI runs $pinned." >&2
    echo "         Rules differ between versions; CI is the authority." >&2
    verdict_scope="$installed, --strict; CI pins $pinned"
fi

# `--force-exclude` makes `excluded:` authoritative even when a path is passed.
# It is inert while none is.
if [[ "$fix" == true ]]; then
    swiftlint lint --fix --quiet --force-exclude
    echo "Applied every violation SwiftLint can correct. Re-linting:"
fi

# Outside `set -e` so its three outcomes can be told apart: SwiftLint exits 2
# when it found violations and 1 for everything else, which is a broken lint and
# not a dirty tree.
set +e
output="$(swiftlint lint --strict --quiet --force-exclude 2>&1)"
status=$?
set -e

if [[ -n "$output" ]]; then
    printf '%s\n' "$output"
fi

# A .swiftlint.yml that does not parse is a warning here, not an error:
# SwiftLint lints with its own default configuration, which walks the whole
# repository and applies rules this project does not use.
if grep -qE 'Falling back to default configuration|is not a valid rule identifier|Invalid configuration' <<<"$output"; then
    echo "error: SwiftLint did not use .swiftlint.yml as written (see above)." >&2
    echo "       It lints with its default configuration when this file is bad, so" >&2
    echo "       neither a pass nor a failure here means anything. Fix the config." >&2
    exit 1
fi

case "$status" in
    0)
        echo "SwiftLint clean ($verdict_scope)."
        ;;
    2)
        echo "error: SwiftLint found violations ($verdict_scope)." >&2
        exit 2
        ;;
    *)
        echo "error: SwiftLint could not run the lint (exit $status). This is not a" >&2
        echo "       report about the code — nothing was checked." >&2
        exit 1
        ;;
esac
