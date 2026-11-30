#!/usr/bin/env bash
#
# Asserts that the local packages' lockfiles pin what the app's pins.
#
# `OpenHikesData` and `OpenHikesShared` each keep a `Package.resolved` of their
# own, and `swift test --package-path` runs their suites against those pins,
# not the app's. The packages are compiled into the app at the app's versions,
# so a package suite is evidence about the app only while the two agree. They
# drift without a sound: Xcode's *Update to Latest Package Versions*, or a
# Dependabot bump for `/` that lands before the one for the package, moves the
# app on, the package's older pin still satisfies its `from:` constraint, and
# its suites keep passing against a version the app no longer ships.
#
# So every pin in a package's lockfile has to appear in the app's under the
# same identity, at the same version and the same revision. The app may pin
# more (its plugins, its own dependencies); a package may not pin anything the
# app does not. The location is not compared, because the same repository is
# spelled with and without `.git` or a trailing slash, and SwiftPM keys a pin
# on its identity.
#
# Exit status:
#   0  every package pin matches the app's
#   1  at least one pin differs from the app's or is missing there
#   2  a lockfile could not be read

set -euo pipefail

usage() {
    cat <<'EOF'
Usage: Scripts/check-resolved-pins.sh [<app Package.resolved> <package Package.resolved>...]

Requires every pin in each package lockfile to appear in the app's lockfile
with the same identity, version and revision, and names each one that does
not. With no arguments, checks OpenHikesData's and OpenHikesShared's lockfiles
against the Xcode project's.
EOF
}

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
    usage
    exit 0
fi

if [[ $# -eq 0 ]]; then
    repository_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
    set -- \
        "$repository_root/OpenHikes.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved" \
        "$repository_root/OpenHikesData/Package.resolved" \
        "$repository_root/OpenHikesShared/Package.resolved"
elif [[ $# -lt 2 ]]; then
    echo "error: give the app's lockfile and at least one package lockfile." >&2
    usage >&2
    exit 2
fi

app="$1"
shift

# One line per pin: identity, version and revision, tab-separated. A pin on a
# branch has no version, which reads as "-" on both sides.
pins() {
    jq -r '.pins[] | [.identity, (.state.version // "-"), (.state.revision // "-")] | @tsv' "$1"
}

if ! app_pins="$(pins "$app" 2>/dev/null)"; then
    echo "error: could not read the pins in $app." >&2
    exit 2
fi

failed=false
for package in "$@"; do
    if ! package_pins="$(pins "$package" 2>/dev/null)"; then
        echo "error: could not read the pins in $package." >&2
        exit 2
    fi
    while IFS=$'\t' read -r identity version revision; do
        [[ -n "$identity" ]] || continue
        app_line="$(printf '%s\n' "$app_pins" | awk -F'\t' -v id="$identity" '$1 == id' | head -n 1)"
        if [[ -z "$app_line" ]]; then
            echo "::error::$package pins $identity $version ($revision), which $app does not pin."
            failed=true
            continue
        fi
        IFS=$'\t' read -r _ app_version app_revision <<< "$app_line"
        if [[ "$version" != "$app_version" || "$revision" != "$app_revision" ]]; then
            echo "::error::$package pins $identity $version ($revision), but $app pins it at $app_version ($app_revision). Resolve the package again so the two agree."
            failed=true
        fi
    done <<< "$package_pins"
done

if [[ "$failed" == true ]]; then
    exit 1
fi
echo "Every package pin matches the app's."
