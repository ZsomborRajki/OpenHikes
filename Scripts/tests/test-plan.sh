#!/usr/bin/env bash

source "$(dirname "${BASH_SOURCE[0]}")/support.sh"

# Swift Testing runs a target the plan says nothing about in parallel, and
# nothing else keeps two unit tests apart (*Writing tests* in AGENTS.md).
current="the test plan runs one test at a time in both unit bundles"
parallel="$(jq -r '("OpenHikesTests", "OpenWidgetTests") as $bundle
    | select(any(.testTargets[]; .target.name == $bundle and .parallelizable == false) | not)
    | $bundle' "$repository_root/OpenHikes.xctestplan")"
if [[ -z "$parallel" ]]; then
    pass
else
    fail 'OpenHikes.xctestplan does not say "parallelizable" : false for these' "$parallel"
fi
