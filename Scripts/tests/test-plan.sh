#!/usr/bin/env bash

source "$(dirname "${BASH_SOURCE[0]}")/support.sh"

# The plan is all that keeps two unit tests apart. They share one App Group and
# one script for the tile server, and Swift Testing runs a target the plan says
# nothing about in parallel.
current="the test plan runs one test at a time in both unit bundles"
serial="$(jq -r '.testTargets[] | select(.parallelizable == false) | .target.name' \
    "$repository_root/OpenHikes.xctestplan" | sort | tr '\n' ' ')"
if [[ "$serial" == "OpenHikesTests OpenWidgetTests " ]]; then
    pass
else
    fail 'OpenHikes.xctestplan does not say "parallelizable" : false for both' "It says so for: ${serial:-none}"
fi
