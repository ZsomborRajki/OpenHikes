#!/usr/bin/env bash

source "$(dirname "${BASH_SOURCE[0]}")/support.sh"

# The package suites run against the packages' own lockfiles, so they speak for
# the app only while those pin what the app's pins. These cases hold the gate
# to naming a pin that moved, and to letting the app pin more than a package.
pins_gate="$repository_root/Scripts/check-resolved-pins.sh"
pins_work="$work/resolved-pins"
mkdir -p "$pins_work"

# A lockfile with one pin per `identity version revision` argument.
write_resolved() {
    local file="$1" separator="" identity version revision
    shift
    {
        printf '{\n  "pins" : [\n'
        for pin in "$@"; do
            read -r identity version revision <<< "$pin"
            printf '%s    { "identity" : "%s", "kind" : "remoteSourceControl",' "$separator" "$identity"
            printf ' "location" : "https://github.com/apple/%s.git",' "$identity"
            printf ' "state" : { "revision" : "%s", "version" : "%s" } }\n' "$revision" "$version"
            separator=","
        done
        printf '  ],\n  "version" : 3\n}\n'
    } > "$file"
}

write_resolved "$pins_work/app.resolved" \
    "swift-algorithms 1.2.1 87e50f483c54e6efd60e885f7f5aa946cee68023" \
    "swift-collections 1.7.6 88754449ab766a739610b660e117762115fabc9c" \
    "swift-numerics 1.1.1 0c0290ff6b24942dadb83a929ffaaa1481df04a2" \
    "swiftlintplugins 0.65.1 ef7d692fc6706e8f5628e26bcafaefa445c58a97"
write_resolved "$pins_work/data.resolved" \
    "swift-algorithms 1.2.1 87e50f483c54e6efd60e885f7f5aa946cee68023" \
    "swift-collections 1.7.6 88754449ab766a739610b660e117762115fabc9c"
write_resolved "$pins_work/shared.resolved" \
    "swift-numerics 1.1.1 0c0290ff6b24942dadb83a929ffaaa1481df04a2"

run_script "check-resolved-pins passes packages whose pins the app pins too" \
    "$pins_gate" "$pins_work/app.resolved" "$pins_work/data.resolved" "$pins_work/shared.resolved"
if expect_status 0; then
    pass
fi

# The drift the gate is for: the app moved on and a package did not.
write_resolved "$pins_work/stale.resolved" \
    "swift-algorithms 1.2.1 87e50f483c54e6efd60e885f7f5aa946cee68023" \
    "swift-collections 1.7.6 0000000000000000000000000000000000000000"
run_script "check-resolved-pins names a package pinned at a revision the app is not" \
    "$pins_gate" "$pins_work/app.resolved" "$pins_work/stale.resolved" "$pins_work/shared.resolved"
if expect_status 1 \
    && expect_contains "$output" "swift-collections" "the annotation" \
    && expect_absent "$output" "swift-algorithms" "the annotation"; then
    pass
fi

write_resolved "$pins_work/older.resolved" \
    "swift-numerics 1.1.0 0c0290ff6b24942dadb83a929ffaaa1481df04a2"
run_script "check-resolved-pins names a package pinned at a version the app is not" \
    "$pins_gate" "$pins_work/app.resolved" "$pins_work/older.resolved"
if expect_status 1 && expect_contains "$output" "swift-numerics 1.1.0" "the annotation"; then
    pass
fi

write_resolved "$pins_work/extra.resolved" \
    "swift-system 1.4.0 61e4ca4b81b9e09e2ec863b00c340eb13497dac6"
run_script "check-resolved-pins names a package pin the app does not have" \
    "$pins_gate" "$pins_work/app.resolved" "$pins_work/extra.resolved"
if expect_status 1 && expect_contains "$output" "swift-system" "the annotation"; then
    pass
fi

run_script "check-resolved-pins refuses a lockfile it cannot read" \
    "$pins_gate" "$pins_work/app.resolved" "$pins_work/missing.resolved"
if expect_status 2 && expect_contains "$output" "missing.resolved" "the error"; then
    pass
fi

run_script "check-resolved-pins holds the repository's own lockfiles together" \
    "$pins_gate"
if expect_status 0; then
    pass
fi
