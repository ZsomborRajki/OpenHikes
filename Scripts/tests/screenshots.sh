#!/usr/bin/env bash

source "$(dirname "${BASH_SOURCE[0]}")/support.sh"

echo "App Store screenshots"

# Which frames get the location grant, and whether it lands after the install
# that would otherwise discard it. The stubbed xcodebuild writes no result
# bundle, so every frame comes out "not shot", which also exercises the retry.
screenshots="$repository_root/Scripts/screenshots.sh"

export OPENHIKES_DUO_POSE_SETTLE_SECONDS=1
export OPENHIKES_DUO_POSE_TURN_SECONDS=1

screens_dd="$work/screens-dd"
mkdir -p "$screens_dd/Build/Products/Debug-iphonesimulator/OpenHikes.app" "$work/screens-out"
export STUB_DEVICES="$work/devices-two-booted.txt"

run_script "screenshots refuses a frame it does not know, before touching a device" \
    "$screenshots" --frame 12 --device "$pro_udid"
if expect_status 2 \
    && expect_contains "$output" "Unknown frame: 12" "the error" \
    && expect_absent "$calls" "simctl erase" "the recorded calls"; then
    pass
fi

# The next option is not a value.
run_script "screenshots needs a value with --output" \
    "$screenshots" --output --no-photos
if expect_status 2 && expect_contains "$output" "Missing value for --output" "the error"; then
    if [[ -z "$calls" ]]; then pass; else fail "called something first" "$calls"; fi
fi

run_script "screenshots grants location to a location frame, after the install" \
    "$screenshots" --frame 3 --no-photos --no-retry --device "$pro_udid" \
    --derived-data "$screens_dd" --output "$work/screens-out"
install_at="$(call_line "simctl install $pro_udid")"
grant_at="$(call_line "simctl privacy $pro_udid grant location-always")"
test_at="$(call_line "xcodebuild test-without-building")"
if expect_status 1 \
    && expect_contains "$output" "FAILED — not shot: 03" "the output" \
    && expect_contains "$calls" "simctl ui $pro_udid appearance dark" "the recorded calls" \
    && expect_contains "$calls" "-only-testing:OpenHikesUITests/ScreenshotUITests/testCapturesNearbyTrails" \
        "the recorded calls" \
    && expect_absent "$calls" "reset location" "the recorded calls"; then
    if (( install_at > 0 && install_at < grant_at && grant_at < test_at )); then
        pass
    else
        fail "expected install, then grant, then test — got lines $install_at, $grant_at, $test_at" "$calls"
    fi
fi

run_script "screenshots shoots map frames without location, and retries only what did not come out" \
    "$screenshots" --frame 5 --frame 3 --no-photos --device "$pro_udid" \
    --derived-data "$screens_dd" --output "$work/screens-out"
reset_at="$(call_line "simctl privacy $pro_udid reset location")"
plain_at="$(call_line "testCapturesChoosingTheMap")"
grant_at="$(call_line "simctl privacy $pro_udid grant location-always")"
located_at="$(call_line "testCapturesNearbyTrails")"
runs="$(printf '%s\n' "$calls" | grep -c "xcodebuild test-without-building" || true)"
if expect_status 1 \
    && expect_contains "$output" "not shot: 05 03 — retrying those once" "the output" \
    && expect_contains "$calls" "simctl ui $pro_udid appearance dark" "the recorded calls"; then
    if (( reset_at > 0 && reset_at < plain_at && plain_at < grant_at && grant_at < located_at )) \
        && [[ "$runs" == 4 ]]; then
        pass
    else
        fail "expected reset, map frame, grant, location frame, and four runs — got lines" \
            "$reset_at $plain_at $grant_at $located_at, $runs run(s)"
    fi
fi

run_script "screenshots skips the library frames when there is no library" \
    "$screenshots" --frame 1 --no-photos --device "$pro_udid" \
    --derived-data "$screens_dd" --output "$work/screens-out"
if expect_status 0 \
    && expect_contains "$output" "nothing left to shoot" "the output" \
    && expect_absent "$calls" "xcodebuild" "the recorded calls"; then
    pass
fi

run_script "screenshots refuses unsupported dimensions before preparing or building" \
    "$screenshots" --frame 3 --device-type 'iPhone 18 Pro'
if expect_status 2 \
    && expect_contains "$output" "Unsupported screenshot device type" "the error" \
    && expect_absent "$calls" "simctl" "the recorded calls" \
    && expect_absent "$calls" "xcodebuild" "the recorded calls"; then
    pass
fi

screens_prepared="$work/devices-screens-prepared.txt"
screens_template_udid="EEEEEEEE-EEEE-EEEE-EEEE-EEEEEEEEEEEE"
cat > "$screens_prepared" <<EOF
== Devices ==
-- iOS 27.0 --
    OpenHikes Pool 1 ($pro_udid) (Booted)
    OpenHikes Template (iPhone 18 Pro Max, iOS 27.0) ($screens_template_udid) (Shutdown)
EOF
mkdir -p "$OPENHIKES_SIM_POOL_DIR" "$OPENHIKES_SIM_DEVICES_DIR/$pro_udid"
printf 'owner=screenshot-tests\npid=\nstarted=\nclaimed=0\n' > "$OPENHIKES_SIM_POOL_DIR/$pro_udid.claim"
printf '{"deviceType":"com.apple.CoreSimulator.SimDeviceType.iPhone-18-Pro-Max"}' \
    > "$OPENHIKES_SIM_DEVICES_DIR/$pro_udid/device.plist"
export STUB_DEVICES="$screens_prepared"

run_script "screenshots uses an acquired pool device without erasing it" \
    "$screenshots" --frame 5 --no-photos --no-retry --prepared-device "$pro_udid" \
    --pool-owner screenshot-tests --derived-data "$screens_dd" --output "$work/screens-out"
if expect_status 1 \
    && expect_contains "$calls" "simctl bootstatus $pro_udid -b" "the recorded calls" \
    && expect_contains "$calls" "simctl ui $pro_udid appearance dark" "the recorded calls" \
    && expect_contains "$calls" "-skipPackagePluginValidation" "the recorded calls" \
    && expect_absent "$calls" "simctl erase" "the recorded calls" \
    && expect_absent "$calls" "simctl shutdown" "the recorded calls" \
    && expect_absent "$calls" "simctl clone" "the recorded calls"; then
    pass
fi

run_script "screenshots refuses a template as a prepared device" \
    "$screenshots" --prepared-device "$screens_template_udid" --pool-owner screenshot-tests
if expect_status 2 \
    && expect_contains "$output" "is not a device in the" "the error" \
    && expect_absent "$calls" "simctl bootstatus" "the recorded calls"; then pass; fi

# One English set serves the listing in every language, so the locale is pinned.
run_script "screenshots pins the simulator and the runner to English" \
    "$screenshots" --frame 5 --no-photos --no-retry --prepared-device "$pro_udid" \
    --pool-owner screenshot-tests --derived-data "$screens_dd" --output "$work/screens-out"
if expect_status 1 \
    && expect_contains "$calls" "AppleLocale -string en_IE" "the recorded calls" \
    && expect_contains "$calls" "AppleLanguages -array en-IE" "the recorded calls" \
    && expect_contains "$calls" "-testLanguage en -testRegion IE" "the recorded calls"; then pass; fi

run_script "screenshots refuses an unknown option before preparing or building" \
    "$screenshots" --frame 5 --no-photos --no-retry --prepared-device "$pro_udid" \
    --pool-owner screenshot-tests --not-a-real-option --derived-data "$screens_dd" --output "$work/screens-out"
if expect_status 2 \
    && expect_contains "$output" "Unknown option: --not-a-real-option" "the error" \
    && expect_absent "$calls" "simctl" "the recorded calls" \
    && expect_absent "$calls" "xcodebuild" "the recorded calls"; then pass; fi

run_script "screenshots refuses another owner's prepared device" \
    "$screenshots" --prepared-device "$pro_udid" --pool-owner another-session
if expect_status 2 \
    && expect_contains "$output" "needs an active pool claim" "the error" \
    && expect_absent "$calls" "simctl bootstatus" "the recorded calls"; then pass; fi

run_script "screenshots refuses a prepared device with the wrong type" \
    "$screenshots" --prepared-device "$pro_udid" --device-type 'iPhone Duo' --pool-owner screenshot-tests
if expect_status 2 \
    && expect_contains "$output" "expected iPhone Duo" "the error" \
    && expect_absent "$calls" "simctl bootstatus" "the recorded calls"; then pass; fi

# A pool iPad's identifier is not its name with dashes: simctl calls an
# `iPad Pro 13-inch (M5)` `iPad-Pro-13-inch-M5-12GB`.
printf '{"deviceType":"com.apple.CoreSimulator.SimDeviceType.iPad-Pro-13-inch-M5-12GB"}' \
    > "$OPENHIKES_SIM_DEVICES_DIR/$pro_udid/device.plist"
run_script "screenshots takes a pool iPad, whose type identifier is not its name" \
    "$screenshots" --frame 5 --no-photos --no-retry --prepared-device "$pro_udid" \
    --device-type 'iPad Pro 13-inch (M5)' --pool-owner screenshot-tests \
    --derived-data "$screens_dd" --output "$work/screens-out"
if expect_status 1 \
    && expect_absent "$output" "expected iPad Pro 13-inch (M5)" "the output" \
    && expect_contains "$calls" "simctl bootstatus $pro_udid -b" "the recorded calls"; then pass; fi

printf '{"deviceType":"com.apple.CoreSimulator.SimDeviceType.iPad-Pro-13-inch-M5-16GB"}' \
    > "$OPENHIKES_SIM_DEVICES_DIR/$pro_udid/device.plist"
run_script "screenshots refuses the 16 GB iPad for the one whose name it begins with" \
    "$screenshots" --prepared-device "$pro_udid" --device-type 'iPad Pro 13-inch (M5)' \
    --pool-owner screenshot-tests
if expect_status 2 \
    && expect_contains "$output" "expected iPad Pro 13-inch (M5)" "the error" \
    && expect_absent "$calls" "simctl bootstatus" "the recorded calls"; then pass; fi
printf '{"deviceType":"com.apple.CoreSimulator.SimDeviceType.iPhone-18-Pro-Max"}' \
    > "$OPENHIKES_SIM_DEVICES_DIR/$pro_udid/device.plist"

STUB_DEVICE_TYPES=/dev/null \
    run_script "screenshots refuses a prepared device when simctl names no such device type" \
    "$screenshots" --prepared-device "$pro_udid" --pool-owner screenshot-tests
if expect_status 2 \
    && expect_contains "$output" "no device type named iPhone 18 Pro Max" "the error" \
    && expect_absent "$calls" "simctl bootstatus" "the recorded calls"; then pass; fi

printf 'owner=screenshot-tests\nreleased=1\n' > "$OPENHIKES_SIM_POOL_DIR/$pro_udid.claim"
run_script "screenshots refuses a released pool claim" \
    "$screenshots" --prepared-device "$pro_udid" --pool-owner screenshot-tests
if expect_status 2 \
    && expect_contains "$output" "needs an active pool claim" "the error" \
    && expect_absent "$calls" "simctl bootstatus" "the recorded calls"; then pass; fi
printf 'owner=screenshot-tests\npid=\nstarted=\nclaimed=0\n' > "$OPENHIKES_SIM_POOL_DIR/$pro_udid.claim"

run_script "screenshots refuses a prepared device that is not a UDID" \
    "$screenshots" --prepared-device 'OpenHikes Pool 1'
if expect_status 2 \
    && expect_contains "$output" "--prepared-device needs a pool device’s UDID" "the error"; then
    pass
fi

run_script "screenshots refuses an unavailable prepared device before changing a simulator" \
    "$screenshots" --prepared-device FFFFFFFF-FFFF-FFFF-FFFF-FFFFFFFFFFFF
if expect_status 2 \
    && expect_contains "$output" "No available prepared iOS simulator" "the error" \
    && expect_absent "$calls" "simctl bootstatus" "the recorded calls" \
    && expect_absent "$calls" "simctl erase" "the recorded calls"; then
    pass
fi

run_script "screenshots selects a repeated frame only once" \
    "$screenshots" --frame 5 --frame 05 --no-photos --no-retry --prepared-device "$pro_udid" \
    --pool-owner screenshot-tests --derived-data "$screens_dd" --output "$work/screens-out"
selections="$(printf '%s\n' "$calls" | grep -o 'only-testing:OpenHikesUITests/ScreenshotUITests/testCapturesChoosingTheMap' \
    | wc -l | tr -d ' ')"
if expect_status 1; then
    if [[ "$selections" == 1 ]]; then pass; else fail "selected the repeated frame $selections times" "$calls"; fi
fi

STUB_XCODEBUILD_TEST_STATUS=65 \
    run_script "screenshots rejects a failed process even when its summary says passed" \
    "$screenshots" --frame 5 --no-photos --no-retry --prepared-device "$pro_udid" \
    --pool-owner screenshot-tests --derived-data "$screens_dd" --output "$work/screens-out"
if expect_status 1 \
    && expect_contains "$output" "failed (xcodebuild 65, log 0)" "the error" \
    && expect_absent "$calls" "xcresulttool export attachments" "the recorded calls"; then
    pass
fi
export STUB_DEVICES="$work/devices-two-booted.txt"

# A device named rather than given by UDID starts clean as a clone of a settled
# template instead of an erase. The template does not exist yet, so the run
# settles one first.
screens_old="C0000000-0000-4000-8000-000000000001"
screens_template="C0000000-0000-4000-8000-000000000002"
screens_clone="C0000000-0000-4000-8000-000000000003"
screens_made="C0000000-0000-4000-8000-000000000005"
cat > "$work/devices-screens.txt" <<EOF
== Devices ==
-- iOS 27.0 --
    OpenHikes Screenshots Test ($screens_old) (Shutdown)
EOF
asset_jobs_table "$screens_template" 0
STUB_DEVICES="$work/devices-screens.txt" \
STUB_CREATED_UDID="$screens_template" STUB_CLONED_UDID="$screens_clone" \
    run_script "screenshots starts a named device clean as a clone of its template" \
    "$screenshots" --frame 1 --no-photos --device "OpenHikes Screenshots Test" \
    --derived-data "$screens_dd" --output "$work/screens-out"
template_name="OpenHikes Template (iPhone 18 Pro Max, iOS 27.0)"
if expect_status 0 \
    && expect_contains "$calls" \
        "simctl create $template_name iPhone 18 Pro Max com.apple.CoreSimulator.SimRuntime.iOS-27-0" \
        "the recorded calls" \
    && expect_contains "$calls" "simctl clone $screens_template OpenHikes Screenshots Test (replacing)" \
        "the recorded calls" \
    && expect_contains "$calls" "simctl delete $screens_old" "the recorded calls" \
    && expect_contains "$calls" "simctl rename $screens_clone OpenHikes Screenshots Test" "the recorded calls" \
    && expect_contains "$calls" "simctl ui $screens_clone appearance dark" "the recorded calls" \
    && expect_contains "$output" "Simulator: OpenHikes Screenshots Test ($screens_clone)" "the output" \
    && expect_absent "$calls" "simctl erase" "the recorded calls"; then
    pass
fi

# A clone that was never made leaves the device where it was, to be erased.
cat > "$work/devices-screens.txt" <<EOF
== Devices ==
-- iOS 27.0 --
    $template_name ($screens_template) (Shutdown)
    OpenHikes Screenshots Test ($screens_old) (Shutdown)
EOF
STUB_DEVICES="$work/devices-screens.txt" STUB_CREATED_UDID="$screens_made" \
    run_script "screenshots erases its device when it cannot be cloned" \
    "$screenshots" --frame 1 --no-photos --device "OpenHikes Screenshots Test" \
    --derived-data "$screens_dd" --output "$work/screens-out"
if expect_status 0 \
    && expect_contains "$calls" "simctl erase $screens_old" "the recorded calls" \
    && expect_absent "$calls" "simctl create" "the recorded calls"; then
    pass
fi

# The rename is the last step, so the device the run started from is gone.
cat > "$work/devices-screens.txt" <<EOF
== Devices ==
-- iOS 27.0 --
    $template_name ($screens_template) (Shutdown)
    OpenHikes Screenshots Test ($screens_old) (Shutdown)
EOF
STUB_DEVICES="$work/devices-screens.txt" STUB_RENAME_FAILS=1 \
STUB_CREATED_UDID="$screens_made" STUB_CLONED_UDID="$screens_clone" \
    run_script "screenshots makes its device again when its clone cannot take the name" \
    "$screenshots" --frame 1 --no-photos --device "OpenHikes Screenshots Test" \
    --derived-data "$screens_dd" --output "$work/screens-out"
if expect_status 0 \
    && expect_contains "$calls" "simctl delete $screens_clone" "the recorded calls" \
    && expect_contains "$output" "Simulator: OpenHikes Screenshots Test ($screens_made)" "the output" \
    && expect_absent "$calls" "simctl erase" "the recorded calls"; then
    pass
fi

# Xcode 27.1's iOS 27.1 runtime runs the iPhone Duo and nothing else, so each
# device type gets the newest runtime that lists it, not the newest there is.
cat > "$work/runtimes-duo.json" <<'EOF'
{"runtimes":[{"identifier":"com.apple.CoreSimulator.SimRuntime.iOS-27-0","supportedDeviceTypes":[{"name":"iPhone 18 Pro"},{"name":"iPhone 18 Pro Max"}]},{"identifier":"com.apple.CoreSimulator.SimRuntime.iOS-27-1","supportedDeviceTypes":[{"name":"iPhone Duo"}]},{"identifier":"com.apple.CoreSimulator.SimRuntime.watchOS-27-0","supportedDeviceTypes":[{"name":"Apple Watch Ultra 4 (49mm)"}]}]}
EOF
cat > "$work/devices-screens.txt" <<EOF
== Devices ==
-- iOS 27.0 --
    OpenHikes Screenshots Test ($screens_old) (Shutdown)
EOF
rm -rf "$OPENHIKES_SIM_TEMPLATE_DIR"
STUB_RUNTIMES="$work/runtimes-duo.json" STUB_DEVICES="$work/devices-screens.txt" \
STUB_CREATED_UDID="$screens_template" STUB_CLONED_UDID="$screens_clone" \
    run_script "screenshots builds its template on the newest runtime that runs the device" \
    "$screenshots" --frame 1 --no-photos --device "OpenHikes Screenshots Test" \
    --derived-data "$screens_dd" --output "$work/screens-out"
if expect_status 0 \
    && expect_contains "$calls" \
        "simctl create $template_name iPhone 18 Pro Max com.apple.CoreSimulator.SimRuntime.iOS-27-0" \
        "the recorded calls" \
    && expect_absent "$calls" "iOS-27-1" "the recorded calls"; then
    pass
fi

# An iPhone Duo's set opens the device, and Scripts/duo-pose.sh opens only a
# booted one, so the clone is listed as it stands once the run has booted it.
cat > "$work/devices-screens.txt" <<EOF
== Devices ==
-- iOS 27.1 --
    OpenHikes Screenshots Test ($screens_old) (Shutdown)
EOF
rm -rf "$OPENHIKES_SIM_TEMPLATE_DIR"
STUB_RUNTIMES="$work/runtimes-duo.json" STUB_DEVICES="$work/devices-screens.txt" \
STUB_CREATED_UDID="$screens_template" STUB_CLONED_UDID="$screens_clone" STUB_CLONED_STATE=Booted \
STUB_DISPLAYS="$work/displays-sideways.json" \
    run_script "screenshots builds an iPhone Duo's template on the runtime that runs one" \
    "$screenshots" --frame 1 --no-photos --device "OpenHikes Screenshots Test" \
    --device-type "iPhone Duo" --derived-data "$screens_dd" --output "$work/screens-out"
if expect_status 0 \
    && expect_contains "$calls" \
        "simctl create OpenHikes Template (iPhone Duo, iOS 27.1) iPhone Duo com.apple.CoreSimulator.SimRuntime.iOS-27-1" \
        "the recorded calls" \
    && expect_contains "$output" "open, the inner display showing, landscape" "the output"; then
    pass
fi

# Each device type's set claims a simulator of its own when --device names
# none, so one type's run never replaces the device another's is on.
screens_duo="C0000000-0000-4000-8000-000000000004"
cat > "$work/devices-screens.txt" <<EOF
== Devices ==
-- iOS 27.1 --
    OpenHikes Screenshots ($screens_old) (Shutdown)
    OpenHikes Screenshots Duo ($screens_duo) (Shutdown)
EOF
rm -rf "$OPENHIKES_SIM_TEMPLATE_DIR"
STUB_RUNTIMES="$work/runtimes-duo.json" STUB_DEVICES="$work/devices-screens.txt" \
STUB_CREATED_UDID="$screens_template" STUB_CLONED_UDID="$screens_clone" STUB_CLONED_STATE=Booted \
STUB_DISPLAYS="$work/displays-sideways.json" \
    run_script "screenshots claims the iPhone Duo's own simulator when none is named" \
    "$screenshots" --frame 1 --no-photos --device-type "iPhone Duo" \
    --derived-data "$screens_dd" --output "$work/screens-out"
if expect_status 0 \
    && expect_contains "$calls" "simctl delete $screens_duo" "the recorded calls" \
    && expect_contains "$calls" "simctl rename $screens_clone OpenHikes Screenshots Duo" "the recorded calls" \
    && expect_contains "$output" "Simulator: OpenHikes Screenshots Duo ($screens_clone)" "the output" \
    && expect_absent "$calls" "simctl delete $screens_old" "the recorded calls"; then
    pass
fi

# See *The iPad* at the top of Scripts/lib/screenshots.sh.
run_script "screenshots shoots an iPad upright, into a set named for the device alone" \
    "$screenshots" --frame 5 --no-photos --no-retry --device "$pro_udid" \
    --device-type 'iPad Pro 13-inch (M5)' --derived-data "$screens_dd" --output "$work/screens-out"
if expect_status 1 \
    && expect_contains "$calls" "xcodebuild test-without-building" "the recorded calls" \
    && expect_contains "$output" "ipad_pro_13_inch_m5_en_ie_$screenshot_test_date" "the output" \
    && expect_absent "$calls" "hinge -d" "the recorded calls"; then
    pass
fi

# The stubbed devicectl lists no displays unless a case gives it some, which is
# what a phone looks like to Scripts/duo-pose.sh — and a Duo that cannot be
# opened must stop the run before a set is shot on the wrong display.
run_script "screenshots stops before building when the device cannot be opened" \
    "$screenshots" --frame 5 --device-type "iPhone Duo" --no-photos --device "$pro_udid" \
    --derived-data "$screens_dd" --output "$work/screens-out"
if expect_status 1 \
    && expect_contains "$output" "it is not an iPhone Duo" "the output" \
    && expect_absent "$calls" "xcodebuild" "the recorded calls"; then
    pass
fi

# Open and upright, where the set is shot on its side: the orientation has
# to reach Scripts/duo-pose.sh, whose read-back then stops the run before it
# builds, rather than a landscape set coming out upright.
STUB_DISPLAYS="$work/displays-open.json" \
    run_script "screenshots opens the Duo on its side, and stops when it does not turn" \
    "$screenshots" --frame 5 --device-type "iPhone Duo" --no-photos --device "$pro_udid" \
    --derived-data "$screens_dd" --output "$work/screens-out"
if expect_status 1 \
    && expect_contains "$output" "The inner display did not turn to landscape" "the output" \
    && expect_absent "$calls" "xcodebuild" "the recorded calls"; then
    pass
fi

# Opening needs hinge, and a machine without it skips the Duo's set: saying
# so, and before a device is erased or anything is built.
OPENHIKES_HINGE="$work/no-hinge" \
    run_script "screenshots skips the Duo's set without hinge, before touching a device" \
    "$screenshots" --frame 5 --device-type "iPhone Duo" --no-photos --device "$pro_udid" \
    --derived-data "$screens_dd" --output "$work/screens-out"
if expect_status 0 \
    && expect_contains "$output" "skipped, the open iPhone Duo needs hinge: hinge is not installed" \
        "the output" \
    && expect_absent "$calls" "simctl erase" "the recorded calls" \
    && expect_absent "$calls" "simctl create" "the recorded calls" \
    && expect_absent "$calls" "xcodebuild" "the recorded calls"; then
    pass
fi
unset OPENHIKES_DUO_POSE_SETTLE_SECONDS OPENHIKES_DUO_POSE_TURN_SECONDS

echo "App Store frame fitting"

# Scripts/lib/fit-screenshot.swift rewrites every frame the screenshot scripts
# export. A landscape capture is stored as its display's portrait pixels with
# an EXIF orientation, and a frame written back without turning it would lie
# on its side wherever the tag is not read. The fixtures are white with their
# first stored pixel red, so where that pixel ends up says which way a frame
# was turned; the probe reads stored pixels and never applies a tag.
frame_fitter="$repository_root/Scripts/lib/fit-screenshot.swift"
fit_work="$work/fit"
mkdir -p "$fit_work"
cat > "$fit_work/make.swift" <<'SWIFT'
import AppKit
import ImageIO
import UniformTypeIdentifiers

// `<name>:<width>x<height>:<EXIF orientation>`, written into the first argument.
let directory = URL(fileURLWithPath: CommandLine.arguments[1])
let space = CGColorSpace(name: CGColorSpace.sRGB)!
for spec in CommandLine.arguments.dropFirst(2) {
    let parts = spec.split(separator: ":")
    let size = parts[1].split(separator: "x").compactMap { Int($0) }
    let orientation = Int(parts[2])!
    let context = CGContext(
        data: nil, width: size[0], height: size[1], bitsPerComponent: 8, bytesPerRow: 0,
        space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
    )!
    context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: size[0], height: size[1]))
    context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
    context.fill(CGRect(x: 0, y: size[1] - 1, width: 1, height: 1))
    let url = directory.appendingPathComponent("\(parts[0]).png")
    let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    let properties: [String: Any] = orientation == 1 ? [:] : [kCGImagePropertyOrientation as String: orientation]
    CGImageDestinationAddImage(destination, context.makeImage()!, properties as CFDictionary)
    guard CGImageDestinationFinalize(destination) else { fatalError("cannot write \(url.path)") }
}
SWIFT
cat > "$fit_work/probe.swift" <<'SWIFT'
import AppKit
import ImageIO

// `<file> <width>x<height> <orientation or none> <corners>`: the stored pixels,
// each corner R where it is red, clockwise from the top left.
for path in CommandLine.arguments.dropFirst() {
    let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil)!
    let image = CGImageSourceCreateImageAtIndex(source, 0, nil)!
    let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] ?? [:]
    let orientation = (properties[kCGImagePropertyOrientation as String] as? Int).map(String.init) ?? "none"
    let width = image.width
    let height = image.height
    let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
    )!
    context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    let pixels = context.data!.assumingMemoryBound(to: UInt8.self)
    let corners = [(0, 0), (width - 1, 0), (width - 1, height - 1), (0, height - 1)].map { x, y in
        let offset = (y * width + x) * 4
        return pixels[offset] > 200 && pixels[offset + 1] < 60 ? "R" : "W"
    }
    print("\((path as NSString).lastPathComponent) \(width)x\(height) \(orientation) \(corners.joined())")
}
SWIFT
swift "$fit_work/make.swift" "$fit_work" right:3x5:6 left:3x5:8 \
    inner-landscape:2006x2852:6 inner-portrait:2006x2852:1 phone:1206x2622:1
for frame in right left inner-landscape inner-portrait phone; do
    cp "$fit_work/$frame.png" "$fit_work/$frame-before.png"
done
run_script "fit-screenshot turns a frame stored on its side upright, either way round, and drops the tag" \
    swift "$frame_fitter" 2007x2853 2853x2007 -- "$fit_work/right.png" "$fit_work/left.png" \
    "$fit_work/inner-landscape.png" "$fit_work/inner-portrait.png" "$fit_work/phone.png"
fit_status="$status"
fit_output="$output"
probe="$(swift "$fit_work/probe.swift" "$fit_work"/*.png)"
if expect_status 0 \
    && expect_contains "$probe" "right-before.png 3x5 6 RWWW" "the fixtures" \
    && expect_contains "$probe" "left-before.png 3x5 8 RWWW" "the fixtures" \
    && expect_contains "$probe" "right.png 5x3 none WRWW" "the fitted frames" \
    && expect_contains "$probe" "left.png 5x3 none WWWR" "the fitted frames"; then
    pass
fi

current="fit-screenshot turns a landscape capture of the open iPhone Duo upright, then fills the pixel it is short"
status="$fit_status"
if expect_status 0 \
    && expect_contains "$probe" "inner-landscape.png 2853x2007 none WRWW" "the fitted frames" \
    && expect_contains "$fit_output" "inner-landscape.png: 2006 × 2852 → 2853 × 2007, turned upright" "the output"; then
    pass
fi

current="fit-screenshot puts back the pixel a capture of the inner display is short"
if expect_contains "$probe" "inner-portrait.png 2007x2853 none RWWW" "the fitted frames"; then
    pass
fi

current="fit-screenshot leaves an upright frame of any other size as it was"
if expect_absent "$fit_output" "phone.png" "the output"; then
    if cmp -s "$fit_work/phone.png" "$fit_work/phone-before.png"; then
        pass
    else
        fail "phone.png was rewritten"
    fi
fi

run_script "screenshots accepts a fitted App Store frame" \
    bash -c 'source "$1"; fit_screenshot_frame "$2"' _ \
    "$repository_root/Scripts/lib/screenshots.sh" "$fit_work/inner-portrait.png"
if expect_status 0; then pass; fi

run_script "screenshots rejects a capture from a device with the wrong dimensions" \
    bash -c 'source "$1"; fit_screenshot_frame "$2"' _ \
    "$repository_root/Scripts/lib/screenshots.sh" "$fit_work/phone.png"
if expect_status 1 \
    && expect_contains "$output" "is not an App Store screenshot size" "the error"; then
    pass
fi

mkdir -p "$fit_work/pixel captures"
cp "$fit_work/inner-portrait.png" "$fit_work/pixel captures/frame.png"
run_script "screenshots reads dimensions when the image path contains pixel and spaces" \
    bash -c 'source "$1"; fit_screenshot_frame "$2"' _ \
    "$repository_root/Scripts/lib/screenshots.sh" "$fit_work/pixel captures/frame.png"
if expect_status 0; then pass; fi

screens_attachments="$work/screens-attachments"
mkdir -p "$screens_attachments"
cp "$fit_work/inner-portrait.png" "$screens_attachments/passed.png"
cp "$fit_work/inner-portrait.png" "$screens_attachments/failed.png"
cat > "$screens_attachments/manifest.json" <<'EOF'
[
  {"testIdentifier":"ScreenshotUITests/testCapturesNearbyTrails()","attachments":[
    {"exportedFileName":"passed.png","suggestedHumanReadableName":"03-nearby-trails_0_uuid.png"}]},
  {"testIdentifier":"ScreenshotUITests/testCapturesRecordingAHike()","attachments":[
    {"exportedFileName":"failed.png","suggestedHumanReadableName":"02-recording-a-hike_0_uuid.png"}]}
]
EOF
cat > "$work/screens-results.json" <<'EOF'
{"testNodes":[{"nodeType":"Test Plan","children":[{"nodeType":"Test Suite","children":[
  {"nodeType":"Test Case","nodeIdentifier":"ScreenshotUITests/testCapturesNearbyTrails()","result":"Passed"},
  {"nodeType":"Test Case","nodeIdentifier":"ScreenshotUITests/testCapturesRecordingAHike()","result":"Failed"}
]}]}]}
EOF
STUB_DEVICES="$screens_prepared" STUB_SCREENSHOT_RESULTS="$work/screens-results.json" \
STUB_SCREENSHOT_ATTACHMENTS="$screens_attachments" STUB_XCODEBUILD_TEST_STATUS=65 \
    run_script "screenshots keeps passing frames from a failing group and retries only the failed frame" \
    "$screenshots" --frame 3 --frame 2 --no-photos --prepared-device "$pro_udid" \
    --pool-owner screenshot-tests --derived-data "$screens_dd" --output "$work/screens-out"
passed_selections="$(printf '%s\n' "$calls" | grep -o 'only-testing:OpenHikesUITests/ScreenshotUITests/testCapturesNearbyTrails' \
    | wc -l | tr -d ' ')"
failed_selections="$(printf '%s\n' "$calls" | grep -o 'only-testing:OpenHikesUITests/ScreenshotUITests/testCapturesRecordingAHike' \
    | wc -l | tr -d ' ')"
if expect_status 1 \
    && expect_contains "$output" "FAILED — not shot: 02" "the output" \
    && expect_absent "$output" "not shot: 03" "the output"; then
    if [[ "$passed_selections" == 1 && "$failed_selections" == 2 \
        && -f "$work/screens-out/iphone_18_pro_max_en_ie_${screenshot_test_date}/03-nearby-trails.png" \
        && ! -f "$work/screens-out/iphone_18_pro_max_en_ie_${screenshot_test_date}/02-recording-a-hike.png" ]]; then
        pass
    else
        fail "expected one passing-frame selection and two failed-frame selections; got $passed_selections/$failed_selections" \
            "$output"
    fi
fi

STUB_SCREENSHOT_RESULTS="$work/screens-results.json" STUB_SCREENSHOT_ATTACHMENTS="$screens_attachments" \
    run_script "screenshots writes a frame under its own name, straight into its marked set" \
    "$screenshots" --frame 3 --no-photos --no-retry --device "$pro_udid" \
    --derived-data "$screens_dd" --output "$work/screens-out"
screens_set="$work/screens-out/iphone_18_pro_max_en_ie_${screenshot_test_date}"
if expect_status 0 \
    && expect_contains "$calls" "simctl ui $pro_udid appearance dark" "the recorded calls"; then
    if [[ -f "$screens_set/03-nearby-trails.png" && -f "$screens_set/.openhikes-screenshot-set" \
        && ! -e "$screens_set/dark" && ! -e "$screens_set/light" ]]; then
        pass
    else
        fail "expected the frame and the set's marker in one folder, with none inside it" "$output"
    fi
fi

# The first date query is before midnight; a second would be the next day.
cat > "$stub_bin/date" <<'STUB'
#!/usr/bin/env bash
if [[ -n "${STUB_SCREENSHOT_DATE_COUNTER:-}" && "$*" == '-u +%F' ]]; then
    count=0
    [[ ! -f "$STUB_SCREENSHOT_DATE_COUNTER" ]] || count="$(cat "$STUB_SCREENSHOT_DATE_COUNTER")"
    printf '%s\n' "$((count + 1))" > "$STUB_SCREENSHOT_DATE_COUNTER"
    if (( count == 0 )); then echo 2026-10-27; else echo 2026-10-28; fi
else
    exec /bin/date "$@"
fi
STUB
chmod +x "$stub_bin/date"
OPENHIKES_SCREENSHOT_DATE='' STUB_SCREENSHOT_DATE_COUNTER="$work/date-count" \
STUB_SCREENSHOT_RESULTS="$work/screens-results.json" STUB_SCREENSHOT_ATTACHMENTS="$screens_attachments" \
    run_script "a screenshot run asks the date once, and keeps it across UTC midnight" \
    "$screenshots" --frame 3 --no-photos --no-retry --device "$pro_udid" \
    --derived-data "$screens_dd" --output "$work/midnight-out"
midnight_set="$work/midnight-out/iphone_18_pro_max_en_ie_2026_10_27"
if expect_status 0; then
    if [[ "$(cat "$work/date-count")" == 1 && -f "$midnight_set/03-nearby-trails.png" ]]; then pass
    else fail "expected one UTC date query and the frame under that date" "$output"; fi
fi

# Capture destinations may also hold photographs and other personal files.
# Planning is read-only; preparation removes only the requested frame numbers.
screens_output="$work/raw-captures"
mkdir -p "$screens_output/old-set"
screens_output="$(cd "$screens_output" && pwd -P)"
touch "$screens_output/summary.png" "$screens_output/old-set/old.png"
run_script "screenshot path planning preserves unrelated files and creates no capture directory" \
    bash -c 'source "$1"; repository_root="$2"; screenshot_output_directory "$3" "iPhone Duo" en_IE' _ \
    "$repository_root/Scripts/lib/screenshot-output.sh" "$repository_root" "$screens_output"
duo_set="$screens_output/iphone_duo_en_ie_${screenshot_test_date}"
if expect_status 0; then
    if [[ "$output" == "$duo_set" && ! -e "$output" \
        && -f "$screens_output/summary.png" && -f "$screens_output/old-set/old.png" ]]; then pass
    else fail "path planning changed existing output" "$output"; fi
fi
mkdir -p "$duo_set"
touch "$duo_set/01-current.png" "$duo_set/02-current.png" \
    "$duo_set/03-stale.png" "$duo_set/notes.txt"
run_script "targeted screenshot preparation replaces its frame and keeps the rest of the batch" \
    bash -c 'source "$1"; screenshot_prepare_output "$2" "$3" false 03' _ \
    "$repository_root/Scripts/lib/screenshot-output.sh" "$screens_output" "$duo_set"
if expect_status 0; then
    if [[ -f "$duo_set/01-current.png" && -f "$duo_set/02-current.png" \
        && -f "$duo_set/notes.txt" && ! -e "$duo_set/03-stale.png" ]]; then pass
    else fail "targeted preparation changed other frames or personal files"; fi
fi
run_script "screenshot paths keep each device's set in its own directory" \
    bash -c 'source "$1"; repository_root="$2"; screenshot_output_directory "$3" "iPhone 18 Pro Max" en_IE' _ \
    "$repository_root/Scripts/lib/screenshot-output.sh" "$repository_root" "$screens_output"
if expect_status 0; then
    if [[ "$output" == "$screens_output/iphone_18_pro_max_en_ie_${screenshot_test_date}" \
        && -f "$duo_set/01-current.png" ]]; then pass
    else fail "expected a separate directory for the phone with the Duo's frame preserved" "$output"; fi
fi
run_script "explicit screenshot cleanup removes marked sets and preserves unowned output" \
    bash -c 'source "$1"; screenshot_prepare_output "$2" "$2/iphone_en_ie_2026_10_28" true 01' _ \
    "$repository_root/Scripts/lib/screenshot-output.sh" "$screens_output"
if expect_status 0; then
    if [[ ! -e "$duo_set" && -f "$screens_output/summary.png" \
        && -f "$screens_output/old-set/old.png" ]]; then pass
    else fail "explicit cleanup removed unowned output or left a marked set"; fi
fi
# Recreate an input for the following refusal checks.
mkdir -p "$duo_set"
touch "$duo_set/01-current.png"
fake_checkout="$work/output-safety-checkout"
mkdir -p "$fake_checkout/Screenshots/Photos"
touch "$fake_checkout/keep" "$fake_checkout/Screenshots/Photos/keep.jpg"
for unsafe in / // "$HOME" "$fake_checkout" "$fake_checkout/Screenshots/Photos" "$work"; do
    run_script "screenshot output refuses root, home, a checkout, its inputs and its parent" \
        bash -c 'source "$1"; repository_root="$2"; screenshot_output_directory "$3" iPhone en_IE' _ \
        "$repository_root/Scripts/lib/screenshot-output.sh" "$fake_checkout" "$unsafe"
    if expect_status 2; then
        if [[ -f "$fake_checkout/keep" && -f "$fake_checkout/Screenshots/Photos/keep.jpg" ]]; then pass
        else fail "unsafe output cleanup removed an input"; fi
    fi
done
run_script "refused output planning does not create a missing source directory" \
    bash -c 'source "$1"; repository_root="$2"; screenshot_output_directory "$2/OpenHikes/Shots/Nested" iPhone en_IE' _ \
    "$repository_root/Scripts/lib/screenshot-output.sh" "$fake_checkout"
if expect_status 2; then
    if [[ ! -e "$fake_checkout/OpenHikes" ]]; then pass
    else fail "refused planning created a source directory"; fi
fi
run_script "valid output planning also leaves missing parents untouched" \
    bash -c 'source "$1"; repository_root="$2"; screenshot_output_directory "$3/missing/nested" iPhone en_IE' _ \
    "$repository_root/Scripts/lib/screenshot-output.sh" "$fake_checkout" "$screens_output"
if expect_status 0; then
    if [[ ! -e "$screens_output/missing" ]]; then pass
    else fail "planning created the output root"; fi
fi
ln -s "$duo_set" "$work/capture-link"
run_script "screenshot output refuses a symbolic link before cleaning it" \
    bash -c 'source "$1"; repository_root="$2"; screenshot_output_directory "$3" iPhone en_IE' _ \
    "$repository_root/Scripts/lib/screenshot-output.sh" "$repository_root" "$work/capture-link"
if expect_status 2; then
    if [[ -f "$duo_set/01-current.png" ]]; then pass
    else fail "a linked capture was cleaned"; fi
fi

preserved_set="$work/screens-out/iphone_18_pro_max_en_ie_${screenshot_test_date}"
mkdir -p "$preserved_set"
touch "$preserved_set/03-prior.png"
preserved_library_set="$work/screens-out/iphone_18_pro_max_en_ie_2026_10_26"
mkdir -p "$preserved_library_set"
touch "$preserved_library_set/.openhikes-screenshot-set" "$preserved_library_set/01-prior.png"
STUB_DEVICES="$screens_prepared" \
STUB_SCREENSHOT_RESULTS="$work/screens-results.json" STUB_SCREENSHOT_ATTACHMENTS="$screens_attachments" \
    run_script "partial screenshot cleanup preserves earlier stamped-library captures" \
    "$screenshots" --frame 1 --frame 3 --clean --no-photos --no-retry --prepared-device "$pro_udid" \
    --pool-owner screenshot-tests --derived-data "$screens_dd" --output "$work/screens-out"
if expect_status 0 && expect_contains "$output" "Keeping earlier captures" "the cleanup decision"; then
    if [[ -f "$preserved_library_set/01-prior.png" ]]; then pass
    else fail "a partial clean run deleted a skipped library frame"; fi
fi
touch "$preserved_set/03-prior.png"
STUB_DEVICES="$screens_prepared" STUB_XCODEBUILD_STATUS=65 \
    run_script "a failed screenshot build preserves earlier captures even with --clean" \
    "$screenshots" --frame 3 --clean --no-photos --no-retry --prepared-device "$pro_udid" \
    --pool-owner screenshot-tests --derived-data "$screens_dd" --output "$work/screens-out"
if expect_status 1; then
    if [[ -f "$preserved_set/03-prior.png" ]]; then pass
    else fail "the failed build erased an earlier capture"; fi
fi
STUB_DEVICES="$screens_prepared" \
    run_script "a screenshot run with nothing to shoot preserves earlier output" \
    "$screenshots" --frame 1 --clean --no-photos --prepared-device "$pro_udid" \
    --pool-owner screenshot-tests --derived-data "$screens_dd" --output "$work/screens-out"
if expect_status 0 && expect_contains "$output" "nothing left to shoot" "the skip"; then
    if [[ -f "$preserved_set/03-prior.png" ]]; then pass
    else fail "the empty selection erased an earlier capture"; fi
fi

# A frame attached before a test fails or crashes is never an upload frame,
# even if xcodebuild's printed summary is green and its exit status is zero.
sed 's/"Passed"/"Failed"/g' "$work/screens-results.json" > "$work/screens-crashed.json"
STUB_DEVICES="$screens_prepared" STUB_SCREENSHOT_RESULTS="$work/screens-crashed.json" \
STUB_SCREENSHOT_ATTACHMENTS="$screens_attachments" \
    run_script "screenshots rejects attachments from tests that did not pass despite a green process" \
    "$screenshots" --frame 3 --no-photos --no-retry --prepared-device "$pro_udid" \
    --pool-owner screenshot-tests --derived-data "$screens_dd" --output "$work/screens-out"
if expect_status 1 \
    && expect_contains "$output" "FAILED — not shot: 03" "the output" \
    && expect_absent "$calls" "xcresulttool export attachments" "the recorded calls"; then pass; fi

for unreadable in "" 'not a test result' '{"testNodes": ' '{"devices": []}' \
    '{"testNodes":{"a":{"nodeType":"Test Case","nodeIdentifier":"ScreenshotUITests/testA()","result":"Passed"}}}'; do
    printf '%s' "$unreadable" > "$work/screens-invalid.json"
    STUB_SCREENSHOT_RESULTS="$work/screens-invalid.json" STUB_SCREENSHOT_ATTACHMENTS="$screens_attachments" \
        run_script "screenshots refuses unreadable structured test results ($unreadable)" \
        bash -c 'set -o pipefail; source "$1"; export_screenshot_frames "$2" "$2-staging"' _ \
        "$repository_root/Scripts/lib/screenshots.sh" "$work/screens-invalid"
    if expect_status 0 \
        && expect_contains "$output" "Could not read screenshot test results" "the error" \
        && expect_absent "$calls" "xcresulttool export attachments" "the recorded calls"; then pass; fi
done

# Every frame of every test that passed, past a test that shot nothing, an
# attachment that lacks a name, and a test that failed one of its two runs.
screens_walk="$work/screens-walk"
mkdir -p "$screens_walk" "$work/screens-walk-out"
for frame in first second twice last; do cp "$fit_work/inner-portrait.png" "$screens_walk/$frame.png"; done
cat > "$screens_walk/manifest.json" <<'EOF'
[
  7,
  {"testIdentifier":"ScreenshotUITests/testShootsNothing()"},
  {"attachments":[{"exportedFileName":"twice.png","suggestedHumanReadableName":"05-nameless_0_uuid.png"}]},
  {"testIdentifier":"ScreenshotUITests/testRunsTwice()","attachments":[
    {"exportedFileName":"twice.png","suggestedHumanReadableName":"04-twice_0_uuid.png"}]},
  {"testIdentifier":"ScreenshotUITests/testShootsTwo()","attachments":[
    {"exportedFileName":"first.png","suggestedHumanReadableName":"01-first_0_uuid.png"},
    7,
    {"suggestedHumanReadableName":"06-no-file_0_uuid.png"},
    {"exportedFileName":"twice.png"},
    {"exportedFileName":"twice.png","suggestedHumanReadableName":[]},
    {"exportedFileName":"second.png","suggestedHumanReadableName":"02-second_0_uuid.png"}]},
  {"testIdentifier":"ScreenshotUITests/testShootsLast()","attachments":[
    {"exportedFileName":"last.png","suggestedHumanReadableName":"03-last_0_uuid.png"}]}
]
EOF
cat > "$work/screens-walk.json" <<'EOF'
{"testNodes":[{"nodeType":"Test Plan","children":[{"nodeType":"Test Suite","children":[
  {"nodeType":"Test Case","nodeIdentifier":"ScreenshotUITests/testShootsNothing()","result":"Passed"},
  {"nodeType":"Test Case","nodeIdentifier":"ScreenshotUITests/testRunsTwice()","result":"Passed"},
  {"nodeType":"Test Case","nodeIdentifier":"ScreenshotUITests/testRunsTwice()","result":"Failed"},
  {"nodeType":"Test Case","nodeIdentifier":"ScreenshotUITests/testShootsTwo()","result":"Passed",
   "children":[{"nodeType":"Repetition","result":"Passed"}]},
  {"nodeType":"Test Case","nodeIdentifier":"ScreenshotUITests/testShootsLast()","result":"Passed"}
]}]}]}
EOF
STUB_SCREENSHOT_RESULTS="$work/screens-walk.json" STUB_SCREENSHOT_ATTACHMENTS="$screens_walk" \
    run_script "screenshots exports every frame of every test that passed, and of no other" \
    bash -c 'source "$1"; output_dir="$2"; export_screenshot_frames "$3" "$3-staging" 2> /dev/null' _ \
    "$repository_root/Scripts/lib/screenshots.sh" "$work/screens-walk-out" "$work/screens-walk-run"
if expect_status 0; then
    walked="$(tr '\n' ' ' <<< "$output")$(cd "$work/screens-walk-out" && printf '%s ' *)"
    if [[ "$walked" == "01 02 03 01-first.png 02-second.png 03-last.png " ]]; then
        pass
    else
        fail "expected the three passing frames and no other" "$walked"
    fi
fi

screens_runs="$work/screens-retention"
for run_number in 01 02 03 04 05 06 07; do
    mkdir -p "$screens_runs/$run_number"
    touch "$screens_runs/$run_number/.complete"
done
mkdir -p "$screens_runs/08" "$screens_runs/active"
run_script "screenshots retains five completed runs and leaves active evidence alone" \
    bash -c 'source "$1"; screenshot_runs_dir="$2"; screenshot_log_dir="$2/08"; finish_screenshot_run' _ \
    "$repository_root/Scripts/lib/screenshots.sh" "$screens_runs"
if expect_status 0; then
    retained="$(find "$screens_runs" -name .complete | wc -l | tr -d ' ')"
    if [[ "$retained" == 5 && ! -d "$screens_runs/03" && -d "$screens_runs/04" \
        && -d "$screens_runs/08" && -d "$screens_runs/active" ]]; then
        pass
    else
        fail "expected only the five newest completed runs and the active run"
    fi
fi
