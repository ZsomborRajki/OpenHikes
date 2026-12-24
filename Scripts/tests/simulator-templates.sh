#!/usr/bin/env bash

source "$(dirname "${BASH_SOURCE[0]}")/support.sh"

# The newest runtime is one the listing says runs the device type, or one it
# names no device types for.
cat > "$work/runtimes-silent.json" <<'EOF'
{"runtimes":[{"identifier":"com.apple.CoreSimulator.SimRuntime.iOS-26-5","supportedDeviceTypes":[{"name":"iPhone 18 Pro"}]},{"identifier":"com.apple.CoreSimulator.SimRuntime.iOS-27-0"},{"identifier":"com.apple.CoreSimulator.SimRuntime.iOS-27-1","supportedDeviceTypes":[{"name":"iPhone 18 Pro Max"}]},{"identifier":"com.apple.CoreSimulator.SimRuntime.watchOS-27-2"}]}
EOF
STUB_RUNTIMES="$work/runtimes-silent.json" \
    run_script "a runtime listed with no device types is not ruled out" \
    bash -c 'source "$1"; newest_simulator_runtime iOS "iPhone 18 Pro"' _ \
    "$repository_root/Scripts/lib/simulator-templates.sh"
if expect_status 0; then
    if [[ "$output" == com.apple.CoreSimulator.SimRuntime.iOS-27-0 ]]; then pass
    else fail "expected the iOS 27.0 runtime" "$output"; fi
fi

# A listing that cannot be read, or that simctl failed after printing, is one
# with nothing in it, which the script that asked says. Failing instead would
# end that script without a word.
listed='{"runtimes":[{"identifier":"com.apple.CoreSimulator.SimRuntime.iOS-27-0"}],
    "devicetypes":[{"name":"iPhone 18 Pro","identifier":"phone"}]}'
for listing in "" "not a listing" '{"runtimes": [{"ident' "{}" "$listed"; do
    printf '%s' "$listing" > "$work/listing-unreadable.json"
    listing_fails=""
    [[ "$listing" != "$listed" ]] || listing_fails=1
    STUB_LISTING_FAILS="$listing_fails" STUB_RUNTIMES="$work/listing-unreadable.json" STUB_DEVICE_TYPES="$work/listing-unreadable.json" \
        run_script "the simulator listings find nothing in one they cannot read ($listing)" \
        bash -c 'set -euo pipefail; source "$1"
            runtime="$(newest_simulator_runtime iOS "iPhone 18 Pro")"
            identifier="$(simulator_device_type_identifier "iPhone 18 Pro")"
            echo "found [$runtime$identifier]"' _ \
        "$repository_root/Scripts/lib/simulator-templates.sh"
    if expect_status 0 && expect_contains "$output" "found []" "the output"; then pass; fi
done
