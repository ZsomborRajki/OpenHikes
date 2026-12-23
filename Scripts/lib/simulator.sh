#!/usr/bin/env bash
#
# Simulator resolution. Sourced, not executable on its own.
#
# `simctl booted` is not a device: with more than one simulator up it is
# whichever one simctl picks, and nothing says when that is not the one the run
# is on. So a name is resolved to exactly one UDID once, up front, and every
# command afterwards is addressed by that UDID.

# `xcrun simctl list devices available`, reduced to `udid<TAB>state<TAB>name`
# for the iOS runtimes only, or for the one iOS version given: a watch can share
# a name with an iPhone.
simulator_devices() {
    local version="${1:-}"
    # The name is matched greedily up to the last two parenthesised groups,
    # since a device name may contain parentheses of its own — the runner image
    # ships `Apple Watch Series 11 (46mm)`.
    xcrun simctl list devices available 2>/dev/null \
        | awk -v version="$version" '/^--/ { ios = ($0 ~ /^-- iOS /) && (version == "" || $0 == "-- iOS " version " --"); next } ios' \
        | sed -nE 's/^[[:space:]]+(.+) \(([0-9A-Fa-f-]{36})\) \(([^()]+)\)[[:space:]]*$/\2	\3	\1/p'
}

# Prints the UDID for a simulator name, or echoes back a UDID that exists. A
# booted device wins over a shutdown one of the same name, because that is the
# one a developer has open. Anything still ambiguous is an error rather than a
# guess, and `--device <UDID>` settles it.
resolve_simulator_udid() {
    local wanted="$1"
    local devices
    devices="$(simulator_devices)"

    if [[ -z "$devices" ]]; then
        echo "No available iOS simulators. Check 'xcrun simctl list devices available'." >&2
        return 1
    fi

    if [[ "$wanted" =~ ^[0-9A-Fa-f]{8}(-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}$ ]]; then
        local known
        known="$(printf '%s\n' "$devices" | awk -F'\t' -v udid="$wanted" 'tolower($1) == tolower(udid) { print $1 }')"
        if [[ -z "$known" ]]; then
            echo "No available iOS simulator with UDID $wanted." >&2
            return 1
        fi
        printf '%s\n' "$known"
        return 0
    fi

    local matches
    matches="$(printf '%s\n' "$devices" | awk -F'\t' -v name="$wanted" '$3 == name')"
    if [[ -z "$matches" ]]; then
        echo "No available iOS simulator named '$wanted'. Available:" >&2
        printf '%s\n' "$devices" | awk -F'\t' '{ print "  " $3 "  (" $1 ", " $2 ")" }' >&2
        return 1
    fi

    local booted
    booted="$(printf '%s\n' "$matches" | awk -F'\t' '$2 == "Booted"')"
    if [[ -n "$booted" ]]; then
        matches="$booted"
    fi

    if (( $(printf '%s\n' "$matches" | wc -l) > 1 )); then
        echo "More than one available iOS simulator named '$wanted':" >&2
        printf '%s\n' "$matches" | awk -F'\t' '{ print "  " $1 "  (" $2 ")" }' >&2
        echo "Pass --device <UDID> to say which one." >&2
        return 1
    fi

    printf '%s\n' "$matches" | cut -f1
}

# Prints the UDID of the simulator with this name on the iOS runtime of the
# selected Xcode's own simulator SDK, for a CI job that has to name its device
# before it builds. A name alone cannot say which that is: the runner image
# carries runtimes newer than its Xcode, and a device of the same name on more
# than one of them on some machines and not on others. xcodebuild's `name=` with
# no `OS=` asks for the newest runtime, which may have none.
sdk_simulator_udid() {
    local wanted="$1"
    local version matches
    version="$(xcrun --sdk iphonesimulator --show-sdk-version 2>/dev/null)" || version=""
    if [[ -z "$version" ]]; then
        echo "The selected Xcode reports no iOS Simulator SDK version." >&2
        return 1
    fi

    matches="$(simulator_devices "$version" | awk -F'\t' -v name="$wanted" '$3 == name { print $1 }')"
    if [[ -z "$matches" ]]; then
        echo "No available iOS $version simulator named '$wanted'. The iOS simulators on this machine are:" >&2
        xcrun simctl list devices available 2>/dev/null | awk '/^--/ { ios = ($0 ~ /^-- iOS /) } ios' >&2
        return 1
    fi

    if (( $(printf '%s\n' "$matches" | wc -l) > 1 )); then
        echo "More than one available iOS $version simulator is named '$wanted':" >&2
        printf '%s\n' "$matches" | sed 's/^/  /' >&2
        return 1
    fi

    printf '%s\n' "$matches"
}
