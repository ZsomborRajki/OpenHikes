#!/usr/bin/env bash
#
# Decides the version and build number a TestFlight upload carries, and the
# tag that names it.
#
# The version is the person's: they type it into the TestFlight workflow. The
# build is one past the highest of that version's `v<version>-<build>` tags
# (*Releasing* in OPERATIONS.md tags every archived commit), in the repository
# this is run in. A build uploaded from Xcode and never tagged is invisible
# here. App Store Connect then refuses the upload by name, and `--build` is the
# way past it.
#
# Each version starts again at build 1, by the owner's choice: App Store Connect
# wants an iOS app's builds to climb only within a version (Apple's TN2420),
# where a Mac app's have to climb across versions.
#
# A checkout that fetched no tags looks the same as a version with none, and
# would start it again at a build App Store Connect has. So a repository with no
# release tag of any version is refused, whether or not a build is given.
#
# A `--build` has to beat the same highest build, because App Store Connect
# would refuse it only after the archive.
#
# The tag must not exist yet: one that moved would map an Organizer crash report
# to the wrong revision.
#
# Prints three `name=value` lines, the shape `$GITHUB_OUTPUT` takes:
#   version=1.5
#   build=7
#   tag=v1.5-7
#
# Exit status:
#   0  the version and build are usable, and the tag is free
#   1  the tag already exists, the build is no higher than one the version
#      has, or there is no release tag here at all
#   2  a usage error: a missing or malformed version or build

set -euo pipefail

# shellcheck source=lib/args.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/args.sh"

usage() {
    cat <<EOF
Usage: Scripts/release-version.sh --version <version> [--build <number>]

Prints the version, build number and tag a TestFlight upload carries.

Options:
  --version <version>  The marketing version, one to three numbers (1.5, 1.5.1)
  --build <number>     The build number (default: one past the highest build
                       tagged for this version, or 1)
  -h, --help           Show this help
EOF
}

version=""
build=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        --version) require_value "$1" "${2:-}"; version="$2"; shift 2 ;;
        --build) require_value "$1" "${2:-}"; build="$2"; shift 2 ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "error: unknown option '$1'." >&2
            usage >&2
            exit 2
            ;;
    esac
done

if [[ -z "$version" ]]; then
    echo "error: --version is required." >&2
    usage >&2
    exit 2
fi

# What `CFBundleShortVersionString` accepts, without leading zeros: "1.05"
# would read as 1.5 in one place and as itself in the tag.
number='(0|[1-9][0-9]*)'
if [[ ! "$version" =~ ^$number(\.$number){0,2}$ ]]; then
    echo "error: '$version' is not a version. Use one to three numbers, such as 1.5 or 1.5.1." >&2
    exit 2
fi

if [[ -n "$build" && ! "$build" =~ ^[1-9][0-9]*$ ]]; then
    echo "error: '$build' is not a build number. Use a whole number above zero." >&2
    exit 2
fi

# Release tags alone: a `vacation` or a `v1.4-20-rc1` names no build, and is no
# sign that the release tags were fetched.
tags="$(git tag --list 'v*')" || exit 1
tags="$(grep -E "^v$number(\.$number){0,2}-[0-9]+\$" <<< "$tags" || true)"
if [[ -z "$tags" ]]; then
    echo "error: no release tag here, so the builds $version has are unknown. Fetch the tags first (git fetch --tags, or fetch-depth: 0 in a workflow)." >&2
    exit 1
fi

highest=0
while IFS= read -r tag; do
    tagged="${tag#"v$version-"}"
    if [[ "$tagged" != "$tag" ]] && (( 10#$tagged > highest )); then
        highest="$(( 10#$tagged ))"
        highest_tag="$tag"
    fi
done <<< "$tags"
next="$(( highest + 1 ))"
if [[ -z "$build" ]]; then
    build="$next"
fi

tag="v$version-$build"
if git rev-parse -q --verify "refs/tags/$tag" > /dev/null; then
    echo "error: $tag already exists, so $version ($build) was uploaded before. The next free build is $next." >&2
    exit 1
fi
# More digits is higher, since a build has no leading zero. Shell arithmetic
# would wrap a build past 2^63 instead, and could find it lower.
if (( ${#build} <= ${#highest} && build <= highest )); then
    echo "error: $version already has build $highest, tagged $highest_tag, so App Store Connect would refuse $version ($build) after the archive. The next free build is $next." >&2
    exit 1
fi

printf 'version=%s\nbuild=%s\ntag=%s\n' "$version" "$build" "$tag"
