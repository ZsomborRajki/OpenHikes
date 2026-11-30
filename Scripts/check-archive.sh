#!/usr/bin/env bash
#
# Checks what an `xcodebuild archive` of the app carries, and what it must not.
#
# An archive that "succeeds" without producing the app, without embedding the
# widget, or without its dSYMs is a green job that proves nothing, and all
# three are silent, since xcodebuild reports ARCHIVE SUCCEEDED either way. So
# this asserts, of the archive it is given:
#
#   - The app binary, the widget and the watch's widgets, and the dSYMs of the
#     app and the widget.
#   - Each of the four products' `.lproj` for every language the project
#     knows (`knownRegions` in `project.pbxproj`, less `en` and `Base`). A
#     catalog compiles a language's `.lproj` only while it holds that
#     translation, and one missing here ships that product without it. The
#     languages are read from the project rather than listed here, so a new
#     language is checked from the change that adds it.
#   - An arm64 slice: this is a device build.
#   - The code only a newer SDK compiles. `MapTrailingBarColumn.swift` asks
#     UIKit where a bar goes behind a gate on the SDK, so an archive from an
#     older Xcode builds, passes everything above, and ships a closed iPhone
#     Duo its map without that layout. The binary imports the symbol only
#     where the call was compiled in.
#   - No StoreKit configuration and no UI-test fixture. The StoreKit file is
#     the scheme's local testing configuration, and the SimulatedLocations
#     fixtures drive `--ui-testing` launches whose consumers are all
#     `#if DEBUG`. Both are kept out by project configuration rather than by
#     anything that fails loudly, so shipping them again would be exactly as
#     silent as it was the first time. The fixture names are read off the
#     folder, because the next fixture is one more file there; a synchronized
#     group copies them flat into the bundle root, so the basename is the
#     whole path.
#
# A list built by scanning is a list that can come back empty, and an empty
# list is a check that passes about nothing, so an empty language or fixture
# list fails.
#
# `OPENHIKES_REPOSITORY_ROOT` points the project file and the fixture folder
# at another tree, which is how `Scripts/run-script-tests.sh` runs this against
# a fixture archive; this is a file rather than a heredoc inside the workflow
# for the reason `Scripts/check-coverage-floor.sh` gives.
#
# Exit status:
#   0  the archive carries what it should and nothing it should not
#   1  something is missing or stray
#   2  bad usage

set -euo pipefail

usage() {
    cat <<'EOF'
Usage: Scripts/check-archive.sh <OpenHikes.xcarchive>

Checks an unsigned archive for its products, their languages, its dSYMs, a
device slice, the code only the newer SDK compiles, and the absence of the
StoreKit configuration and the UI-test fixtures.
EOF
}

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
    usage
    exit 0
fi

archive="${1:-}"
if [[ -z "$archive" || $# -gt 1 ]]; then
    echo "error: give exactly one archive." >&2
    usage >&2
    exit 2
fi

repository_root="${OPENHIKES_REPOSITORY_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
project="$repository_root/OpenHikes.xcodeproj/project.pbxproj"
fixture_folder="$repository_root/OpenHikes/SimulatedLocations"

# The project object's `knownRegions`, read as the property list the project
# file is, one entry per line. Parsing it by line once dropped any entry
# sharing a line with `knownRegions = (`, and so passed an archive missing
# that language; plutil reads the array however it is laid out.
project_object="$(/usr/bin/plutil -extract rootObject raw -o - -- "$project" 2>/dev/null || true)"
languages=""
if [[ -n "$project_object" ]]; then
    index=0
    while region="$(/usr/bin/plutil -extract "objects.$project_object.knownRegions.$index" raw -o - -- "$project" 2>/dev/null)"; do
        if [[ "$region" != "en" && "$region" != "Base" ]]; then
            languages+="$region"$'\n'
        fi
        index=$((index + 1))
    done
fi
languages="${languages%$'\n'}"
if [[ -z "$languages" ]]; then
    echo "::error::Found no languages but English in $project's knownRegions, and this check of the archive's translations now proves nothing."
    exit 1
fi

app="$archive/Products/Applications/OpenHikes.app"
widget="$app/PlugIns/OpenWidgetExtension.appex"
watch="$app/Watch/OpenHikesWatch.app"
watch_widgets="$watch/PlugIns/OpenHikesWatchWidgets.appex"

paths=("$app/OpenHikes" "$widget" "$watch_widgets")
while IFS= read -r language; do
    paths+=(
        "$app/$language.lproj"
        "$widget/$language.lproj"
        "$watch/$language.lproj"
        "$watch_widgets/$language.lproj"
    )
done <<< "$languages"
paths+=(
    "$archive/dSYMs/OpenHikes.app.dSYM"
    "$archive/dSYMs/OpenWidgetExtension.appex.dSYM"
)

status=0
for path in "${paths[@]}"; do
    if [[ -e "$path" ]]; then
        echo "  ok      $path"
    else
        echo "::error::The archive is missing $path"
        status=1
    fi
done

if [[ -e "$app/OpenHikes" ]]; then
    arches="$(lipo -archs "$app/OpenHikes" || true)"
    echo "  arches  $arches"
    if [[ "$arches" != *arm64* ]]; then
        echo "::error::The archived binary has no arm64 slice — this is not a device build."
        status=1
    fi
    # Read into a variable first: a `grep -q` on the pipe closes it early, and
    # under `pipefail` the writer's failure would read as a missing symbol.
    imports="$(nm -u "$app/OpenHikes" || true)"
    if [[ "$imports" == *LayoutRegionV3bar6onEdge6extent* ]]; then
        echo "  ok      the bar layout region is compiled in"
    else
        echo "::error::The archived app never asks UIKit for a bar's layout region: it was built with an SDK older than iOS 27.1, and the closed iPhone Duo's layout is compiled out (MapTrailingBarColumn.swift)."
        status=1
    fi
fi

fixtures="$(find "$fixture_folder" -type f ! -name '.*' 2>/dev/null || true)"
if [[ -z "$fixtures" ]]; then
    echo "::error::Found no UI-test fixtures to look for — OpenHikes/SimulatedLocations moved or emptied, and this check now proves nothing."
    exit 1
fi
strays=0
while IFS= read -r fixture; do
    name="$(basename "$fixture")"
    if [[ -e "$app/$name" ]]; then
        echo "::error::UI-test fixture in the archived app: $name"
        strays=1
    fi
done <<< "$fixtures"
if [[ -d "$app" ]]; then
    while IFS= read -r configuration; do
        echo "::error::StoreKit configuration in the archived app: ${configuration#"$app/"}"
        strays=1
    done < <(find "$app" -name '*.storekit')
fi
if [[ "$strays" == 0 ]]; then
    echo "  ok      no StoreKit configuration or UI-test fixture in the app"
else
    status=1
fi
exit "$status"
