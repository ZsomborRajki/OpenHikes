#!/usr/bin/env bash

source "$(dirname "${BASH_SOURCE[0]}")/support.sh"

# Scripts/duo-pose.sh reads the display state back: a fold that did not happen
# must be an error, and say whether the angle or the display failed.
duo_pose="$repository_root/Scripts/duo-pose.sh"
export STUB_DEVICES="$work/devices-two-booted.txt"

export OPENHIKES_DUO_POSE_SETTLE_SECONDS=1
export OPENHIKES_DUO_POSE_TURN_SECONDS=1

run_script "duo-pose refuses to guess a device" "$duo_pose" open
if expect_status 2 && expect_contains "$output" "--device is required" "the error"; then
    pass
fi

run_script "duo-pose needs a value with --device" \
    "$duo_pose" open --device --orientation landscape
if expect_status 2 && expect_contains "$output" "Missing value for --device" "the error"; then
    if [[ -z "$calls" ]]; then pass; else fail "called something first" "$calls"; fi
fi

run_script "duo-pose refuses an orientation it does not know" \
    "$duo_pose" open --device "$pro_udid" --orientation sideways
if expect_status 2 \
    && expect_contains "$output" "Unknown orientation: sideways" "the error" \
    && expect_absent "$calls" "hinge -d" "the recorded calls"; then
    pass
fi

run_script "duo-pose refuses a device with one display" "$duo_pose" open --device "$pro_udid"
if expect_status 1 \
    && expect_contains "$output" "it is not an iPhone Duo" "the error" \
    && expect_absent "$calls" "hinge -d" "the recorded calls"; then
    pass
fi

STUB_DISPLAYS="$work/displays-open.json" \
    run_script "duo-pose opens the hinge to 180° and reads the inner display back" \
    "$duo_pose" open --device "$pro_udid"
if expect_status 0 \
    && expect_contains "$calls" "hinge -d $pro_udid -t 1 set 180" "the recorded calls" \
    && expect_absent "$calls" " orient " "the recorded calls" \
    && expect_absent "$output" "could not confirm" "the output" \
    && expect_contains "$output" "open, the inner display showing, portrait" "the output"; then
    pass
fi

# A post that does not take is tried again by way of half-open, which is a
# change from any angle; only when that does not take either is it an error.
# hinge confirmed every angle, so the error blames the display, not the event.
duo_displays true false rot0 > "$work/displays-closed.json"
STUB_DISPLAYS="$work/displays-closed.json" \
    run_script "duo-pose tries half-open, then says the simulator stopped following the hinge" \
    "$duo_pose" open --device "$pro_udid"
unfolds="$(printf '%s\n' "$calls" | grep -c "set 180" || true)"
if expect_status 1 \
    && expect_contains "$output" "The hinge reached 180°, but the inner display did not become active" \
        "the error" \
    && expect_contains "$output" "stopped following the hinge" "the error"; then
    if [[ "$unfolds" == 2 && "$(call_line "set 90")" -gt "$(call_line "set 180")" ]]; then
        pass
    else
        fail "expected 180°, then 90°, then 180° again" "$calls"
    fi
fi

# An angle hinge could not set, and a display that never changed: the event is
# what failed, so the error carries hinge's own word and says where a newer
# hinge would come from, rather than blaming the simulator.
STUB_HINGE_ANGLE_FAILS=1 STUB_DISPLAYS="$work/displays-closed.json" \
    run_script "duo-pose blames the event when the angle never arrives" \
    "$duo_pose" open --device "$pro_udid"
if expect_status 1 \
    && expect_contains "$output" "hinge failed to set the angle to 180°" "the error" \
    && expect_contains "$output" "did not reach 180.0" "the error" \
    && expect_contains "$output" "brew upgrade hinge" "the error" \
    && expect_absent "$output" "stopped following" "the error"; then
    pass
fi

# The other way round, as when only hinge's reading of the angle breaks. hinge
# posts nothing where CoreMotion cannot report, so the angle goes out once more
# unconfirmed; the display took over, and a frame is shot on the display, so
# the pose stands — with a word about the angle.
STUB_HINGE_ANGLE_FAILS=1 STUB_DISPLAYS="$work/displays-open.json" \
    run_script "duo-pose takes a fold the display shows, warning that the angle went unconfirmed" \
    "$duo_pose" open --device "$pro_udid"
if expect_status 0 \
    && expect_contains "$calls" "hinge -d $pro_udid -t 0 set 180" "the recorded calls" \
    && expect_contains "$output" "could not confirm the angle" "the warning" \
    && expect_contains "$output" "did not reach 180.0" "the warning" \
    && expect_contains "$output" "open, the inner display showing, portrait" "the output"; then
    pass
fi

# Without hinge a Duo cannot be opened, and the error says what to install.
OPENHIKES_HINGE="$work/no-hinge" STUB_DISPLAYS="$work/displays-closed.json" \
    run_script "duo-pose says what to install when it has to open a Duo without hinge" \
    "$duo_pose" open --device "$pro_udid"
if expect_status 1 \
    && expect_contains "$output" "cannot be opened: hinge is not installed" "the error" \
    && expect_contains "$output" "brew install artemnovichkov/tap/hinge" "the error" \
    && expect_absent "$calls" "hinge -" "the recorded calls"; then
    pass
fi

# A simulator boots closed, so a closed pose needs no fold: without hinge it is
# read back, and holds when the cover is already showing, upright.
OPENHIKES_HINGE="$work/no-hinge" STUB_DISPLAYS="$work/displays-closed.json" \
    run_script "duo-pose reads a closed Duo back without hinge" \
    "$duo_pose" closed --device "$pro_udid"
if expect_status 0 \
    && expect_contains "$output" "closed, the cover display showing, portrait" "the output"; then
    pass
fi

OPENHIKES_HINGE="$work/no-hinge" STUB_DISPLAYS="$work/displays-open.json" \
    run_script "duo-pose says what to install when a closed pose needs a fold after all" \
    "$duo_pose" closed --device "$pro_udid"
if expect_status 1 \
    && expect_contains "$output" "The cover display is not active, and closing the Duo needs hinge" \
        "the error" \
    && expect_contains "$output" "brew install artemnovichkov/tap/hinge" "the error"; then
    pass
fi

# Open, but on its side: every device orientation is tried, and the run fails
# when none of them stands the interface upright, rather than reporting the
# pose it asked for.
STUB_DISPLAYS="$work/displays-sideways.json" \
    run_script "duo-pose fails when the display never turns the way it was asked" \
    "$duo_pose" open --device "$pro_udid"
turns="$(printf '%s\n' "$calls" | grep -c " orient " || true)"
if expect_status 1 \
    && expect_contains "$output" "The inner display did not turn to portrait" "the error"; then
    if [[ "$turns" == 4 ]]; then
        pass
    else
        fail "expected every device orientation to be tried once — got $turns" "$calls"
    fi
fi

# The same state is the pose asked for when landscape is: the inner display
# opens on its side, so nothing is turned.
STUB_DISPLAYS="$work/displays-sideways.json" \
    run_script "duo-pose takes the inner display in landscape the way it opens" \
    "$duo_pose" open --device "$pro_udid" --orientation landscape
if expect_status 0 \
    && expect_absent "$calls" " orient " "the recorded calls" \
    && expect_contains "$output" "open, the inner display showing, landscape" "the output"; then
    pass
fi
