#!/usr/bin/env bash

source "$(dirname "${BASH_SOURCE[0]}")/support.sh"

cat > "$work/devices-two-runtimes.txt" <<'EOF'
== Devices ==
-- iOS 27.0 --
    iPhone 18 Pro (66666666-6666-6666-6666-666666666666) (Shutdown)
-- iOS 27.2 --
    iPhone 18 Pro (77777777-7777-7777-7777-777777777777) (Shutdown)
EOF

# The CI unit-test and accessibility jobs name their device before they boot or
# build anything, with sdk_simulator_udid: the device of that name on the
# runtime of the Xcode's own SDK, whichever newer runtimes the image adds, with
# or without a namesake.
simulator_lib="$repository_root/Scripts/lib/simulator.sh"

STUB_DEVICES="$work/devices-two-runtimes.txt" STUB_IOS_SDK_VERSION="27.0" \
    run_script "sdk_simulator_udid picks the device on the SDK's runtime, not the newest" \
        bash -c 'source "$1"; sdk_simulator_udid "$2"' _ "$simulator_lib" "iPhone 18 Pro"
if expect_status 0 && [[ "$output" == "66666666-6666-6666-6666-666666666666" ]]; then
    pass
elif [[ "$status" == 0 ]]; then
    fail "printed something other than the iOS 27.0 device's UDID" "$output"
fi

STUB_DEVICES="$work/devices-two-runtimes.txt" STUB_IOS_SDK_VERSION="27.1" \
    run_script "sdk_simulator_udid refuses a name the SDK's runtime has no device of" \
        bash -c 'source "$1"; sdk_simulator_udid "$2"' _ "$simulator_lib" "iPhone 18 Pro"
if expect_status 1 \
    && expect_contains "$output" "No available iOS 27.1 simulator named 'iPhone 18 Pro'" "the error" \
    && expect_contains "$output" "-- iOS 27.2 --" "the device list"; then
    pass
fi

STUB_DEVICES="$work/devices-two-runtimes.txt" \
    run_script "sdk_simulator_udid fails when the Xcode has no iOS Simulator SDK" \
        bash -c 'source "$1"; sdk_simulator_udid "$2"' _ "$simulator_lib" "iPhone 18 Pro"
if expect_status 1 && expect_contains "$output" "no iOS Simulator SDK" "the error"; then
    pass
fi
