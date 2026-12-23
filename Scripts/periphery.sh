#!/bin/bash
#
# Runs Periphery's unused-code scan against .periphery.yml, at the version
# pinned below, and fails when the scan did not read that file.
#
# The scan itself is not a pass/fail signal, and this exits 0 whether or not it
# found anything. What it decides is whether the run was a report at all:
# Periphery treats a configuration it does not understand as a warning and scans
# on, and an older one prints a clean result having read none of the code
# (.periphery.yml says how). So a version below the pin is an error, not the
# warning Scripts/lint.sh settles for.
#
# **It builds the index itself, into a folder of this checkout's own**, and
# hands Periphery that index with `--index-store-path`. Left to build on its
# own, Periphery 3.8.0 puts every checkout's scan of this project in the same
# derived-data folder and reads every unit in it, so another checkout's code is
# reported as unused here, or hides a finding. `.build/periphery` is gitignored
# and hidden from SwiftLint's `**/.*` exclude.
#
# `Scripts/periphery.sh --help` prints the options and the exit statuses.
#
set -euo pipefail

cd "$(dirname "$0")/.."

usage() {
    cat <<'EOF'
Usage: Scripts/periphery.sh [--exclude-tests] [--derived-data <path>]

Scans for unreferenced declarations with the configuration in .periphery.yml,
at the version this script pins. Findings are candidates to read, not a
verdict — see the comments in .periphery.yml before acting on one.

Options:
  --derived-data <path>
                  Build the index here rather than in .build/periphery. Each
                  checkout needs its own: Periphery reads every unit in the
                  index store it is given, whichever checkout wrote it
  --exclude-tests Report the declarations only the tests reach, at the cost of
                  listing every deliberate test seam alongside them
  -h, --help      Show this help

Exit status:
  0   the scan ran against .periphery.yml; anything it found is above
  1   the build failed, Periphery could not run, or it ran without reading
      .periphery.yml

The scan builds the project with indexing enabled into .build/periphery, this
checkout's own folder, and takes minutes on a cold one, which is why it is
neither part of the build nor of CI.
EOF
}

exclude_tests=false
show_help=false
derived_data=".build/periphery"
# Every argument, not just the first, and --help only after the whole line has
# been read.
while [[ $# -gt 0 ]]; do
    case "$1" in
        --exclude-tests)
            exclude_tests=true
            shift
            ;;
        --derived-data)
            if [[ $# -lt 2 || -z "$2" ]]; then
                echo "error: --derived-data needs a path." >&2
                usage >&2
                exit 2
            fi
            derived_data="$2"
            shift 2
            ;;
        -h|--help)
            show_help=true
            shift
            ;;
        *)
            echo "error: unknown option '$1'." >&2
            usage >&2
            exit 2
            ;;
    esac
done

if [[ "$show_help" == true ]]; then
    usage
    exit 0
fi

# The version .periphery.yml is written for.
pinned="3.8.0"

if ! command -v periphery >/dev/null 2>&1; then
    echo "error: periphery is not installed. Expected version $pinned or newer." >&2
    echo "       brew install periphery" >&2
    exit 1
fi

installed="$(periphery version)"
if [[ "$installed" != "$pinned" ]]; then
    oldest="$(printf '%s\n%s\n' "$installed" "$pinned" | sort -V | head -1)"
    if [[ "$oldest" == "$installed" ]]; then
        echo "error: periphery $installed installed, but .periphery.yml needs $pinned or newer." >&2
        echo "       $installed reads none of this configuration and still reports a" >&2
        echo "       result — on this project, a clean one it reached without indexing" >&2
        echo "       a single Swift file. brew upgrade periphery." >&2
        exit 1
    fi
    # Newer than the pin is only a warning: a release can add findings, and the
    # report is read rather than enforced.
    echo "warning: periphery $installed installed, Scripts/periphery.sh pins $pinned." >&2
fi

index_store="$derived_data/Index.noindex/DataStore"
scan_arguments=(scan --quiet --disable-update-check --index-store-path "$index_store")
if [[ "$exclude_tests" == true ]]; then
    scan_arguments+=(--exclude-tests)
fi

echo "Building the index into $derived_data. This takes minutes on a cold folder."

# Periphery's own build, as 3.8.0 runs it, pointed at this checkout's folder.
# The settings after `build-for-testing` are the ones Periphery adds to turn
# indexing on and signing off. The last two are this project's:
#
#   - `-skipPackagePluginValidation`, because a fresh derived-data folder hits
#     the SwiftLintPlugins fingerprint check, and the build fails before
#     anything is indexed.
#   - The simulator destination, because with none xcodebuild resolves the
#     scheme against "Any iOS Device" and finds no test host for
#     OpenWidgetTests.
#
# The log goes to a file, because the build's warnings are not what this script
# reports on, and a failed build is shown from its tail.
build_log="$derived_data/periphery-build.log"
mkdir -p "$derived_data"
set +e
xcodebuild -project OpenHikes.xcodeproj -scheme OpenHikes -parallelizeTargets \
    -derivedDataPath "$derived_data" -quiet build-for-testing \
    CODE_SIGNING_ALLOWED=NO ENABLE_BITCODE=NO DEBUG_INFORMATION_FORMAT=dwarf \
    COMPILER_INDEX_STORE_ENABLE=YES INDEX_ENABLE_DATA_STORE=YES \
    -skipPackagePluginValidation -destination 'generic/platform=iOS Simulator' \
    > "$build_log" 2>&1
build_status=$?
set -e

if [[ "$build_status" != 0 ]]; then
    tail -n 40 "$build_log" >&2
    echo "error: the build Periphery reads its index from failed (exit $build_status)." >&2
    echo "       Nothing was scanned. The whole log is $build_log." >&2
    exit 1
fi

echo "Scanning with periphery $installed."

# Outside `set -e` so a build that failed can be told apart from a scan that
# ran: both leave Periphery's own diagnostics in the output, and only the second
# is a report about this project's code.
set +e
output="$(periphery "${scan_arguments[@]}" 2>&1)"
status=$?
set -e

if [[ -n "$output" ]]; then
    printf '%s\n' "$output"
fi

if grep -qE "invalid key|Unknown option '|option is required" <<<"$output"; then
    echo "error: Periphery did not read .periphery.yml as written (see above)." >&2
    echo "       It scans on with whatever it did understand, so neither a finding" >&2
    echo "       nor a clean result here means anything. Fix the config." >&2
    exit 1
fi

if [[ "$status" != 0 ]]; then
    echo "error: Periphery could not complete the scan (exit $status). This is not a" >&2
    echo "       report about the code — nothing was analysed." >&2
    exit 1
fi

echo "Periphery scan complete ($installed). Read a finding before acting on it."
