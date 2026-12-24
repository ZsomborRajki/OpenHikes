#!/usr/bin/env bash

source "$(dirname "${BASH_SOURCE[0]}")/support.sh"

# Every case names its owner, so nothing here reads the Claude Code session this
# suite may be running in, and the claims go into the work directory.
#
# Starting clean is a clone of the pool's template, settled by the first case
# below, and an erase only when none can be settled. A clone has a new UDID, so
# a case that replaces Pool 1 moves `pool_one` on to the clone.
sim_pool="$repository_root/Scripts/sim-pool.sh"
export OPENHIKES_SIM_POOL_DIR="$work/sim-pool"
pool_fixture="$work/devices-pool.txt"
pool_one="A0000000-0000-4000-8000-000000000001"
pool_two="A0000000-0000-4000-8000-000000000002"
pool_template="A0000000-0000-4000-8000-0000000000f0"
pool_template_name="OpenHikes Template (iPhone 18 Pro, iOS 27.0)"
cat > "$pool_fixture" <<'EOF'
== Devices ==
-- watchOS 27.0 --
    Apple Watch SE 3 (40mm) (33333333-3333-3333-3333-333333333333) (Shutdown)
-- iOS 27.0 --
    iPhone 18 Pro (77777777-7777-7777-7777-777777777777) (Booted)
EOF
export STUB_DEVICES="$pool_fixture"
asset_jobs_table "$pool_template" 0

# The stubs on PATH, for a step between cases that is not itself a case.
pool_step() {
    PATH="$stub_bin:/usr/bin:/bin:/usr/sbin:/sbin" "$sim_pool" "$@" >/dev/null 2>&1
}

STUB_CREATED_UDID="$pool_template" STUB_CLONED_UDID="$pool_one" \
    run_script "sim-pool settles a template and clones the first device from it" \
    "$sim_pool" acquire --owner alpha
settled_at="$(call_line "simctl shutdown $pool_template")"
cloned_at="$(call_line "simctl clone $pool_template OpenHikes Pool 1")"
if expect_status 0 \
    && expect_contains "$calls" \
        "simctl create $pool_template_name iPhone 18 Pro com.apple.CoreSimulator.SimRuntime.iOS-27-0" \
        "the recorded calls" \
    && expect_contains "$calls" "simctl bootstatus $pool_template -b" "the recorded calls" \
    && expect_contains "$calls" "simctl bootstatus $pool_one -b" "the recorded calls" \
    && expect_contains "$calls" "simctl privacy $pool_one grant photos tappium.com.OpenHikes" "the recorded calls" \
    && expect_absent "$calls" "simctl create OpenHikes Pool" "the recorded calls" \
    && expect_absent "$calls" "simctl erase" "the recorded calls" \
    && expect_absent "$calls" "77777777" "the recorded calls"; then
    if [[ "$(printf '%s\n' "$output" | tail -n 1)" != "$pool_one" ]]; then
        fail "did not end its output with the device's UDID" "$output"
    elif (( settled_at == 0 || settled_at > cloned_at )); then
        fail "cloned the template before shutting it down — lines $settled_at, $cloned_at" "$calls"
    else
        pass
    fi
fi

run_script "sim-pool gives an owner back its own device, data and all" \
    "$sim_pool" acquire --owner alpha
if expect_status 0 \
    && expect_contains "$output" "$pool_one" "the output" \
    && expect_absent "$calls" "simctl create" "the recorded calls" \
    && expect_absent "$calls" "simctl clone" "the recorded calls" \
    && expect_absent "$calls" "simctl erase" "the recorded calls" \
    && expect_contains "$calls" "simctl privacy $pool_one grant photos tappium.com.OpenHikes" "the recorded calls"; then
    pass
fi

STUB_CLONED_UDID="$pool_two" \
    run_script "sim-pool clones the next number from the settled template" \
    "$sim_pool" acquire --owner beta
if expect_status 0 \
    && expect_contains "$calls" "simctl clone $pool_template OpenHikes Pool 2" "the recorded calls" \
    && expect_contains "$output" "$pool_two" "the output" \
    && expect_absent "$calls" "simctl create" "the recorded calls" \
    && expect_absent "$calls" "simctl bootstatus $pool_template" "the recorded calls"; then
    pass
fi

OPENHIKES_SIM_POOL_MAX=2 \
    run_script "sim-pool refuses to grow past its cap" \
    "$sim_pool" acquire --owner gamma
if expect_status 1 \
    && expect_contains "$output" "at its cap of 2" "the error" \
    && expect_contains "$output" "$pool_template_name  $pool_template  Shutdown settled 0d ago" \
        "the status it printed" \
    && expect_absent "$calls" "simctl create" "the recorded calls" \
    && expect_absent "$calls" "simctl clone" "the recorded calls"; then
    pass
fi

# The next option is not the owner's name.
run_script "sim-pool needs a value with --owner" \
    "$sim_pool" acquire --owner --keep-data
if expect_status 2 \
    && expect_contains "$output" "Missing value for --owner" "the error" \
    && expect_absent "$calls" "simctl" "the recorded calls"; then
    pass
fi

run_script "sim-pool release gives the device back" \
    "$sim_pool" release --owner alpha
if expect_status 0 \
    && expect_contains "$output" "Released OpenHikes Pool 1" "the output" \
    && expect_contains "$(cat "$OPENHIKES_SIM_POOL_DIR/$pool_one.claim")" "released=" "the claim"; then
    pass
fi

# Nobody has had it since, so there is nothing to clean: the same device, as
# its owner left it.
run_script "sim-pool gives a released device back to its last owner untouched" \
    "$sim_pool" acquire --owner alpha
if expect_status 0 \
    && expect_contains "$output" "$pool_one" "the output" \
    && expect_absent "$calls" "simctl clone" "the recorded calls" \
    && expect_absent "$calls" "simctl delete" "the recorded calls" \
    && expect_absent "$calls" "simctl erase" "the recorded calls"; then
    pass
fi
pool_step release --owner alpha || true

pool_one_clone="A0000000-0000-4000-8000-000000000003"
STUB_CLONED_UDID="$pool_one_clone" \
    run_script "sim-pool hands a released device to the next owner as a clean clone" \
    "$sim_pool" acquire --owner gamma
if expect_status 0 \
    && expect_contains "$output" "$pool_one_clone" "the output" \
    && expect_contains "$calls" "simctl clone $pool_template OpenHikes Pool 1 (replacing)" "the recorded calls" \
    && expect_contains "$calls" "simctl delete $pool_one" "the recorded calls" \
    && expect_contains "$calls" "simctl rename $pool_one_clone OpenHikes Pool 1" "the recorded calls" \
    && expect_absent "$calls" "simctl erase" "the recorded calls" \
    && expect_absent "$calls" "simctl create" "the recorded calls"; then
    # The grant on the clone, after it has taken Pool 1's name.
    renamed_at="$(call_line "simctl rename $pool_one_clone")"
    grant_at="$(call_line "simctl privacy $pool_one_clone grant photos")"
    if (( renamed_at > 0 && grant_at > renamed_at )); then
        pass
    else
        fail "granted the photo library before the clone took over, or not at all" "$calls"
    fi
fi
pool_one="$pool_one_clone"

# A claim whose process has exited is one nobody holds. The PID is a process
# this suite started and waited for, so it is certainly gone.
true & dead_pid=$!
wait "$dead_pid"
printf 'owner=gamma\npid=%s\nstarted=\nclaimed=0\n' "$dead_pid" > "$OPENHIKES_SIM_POOL_DIR/$pool_one.claim"
run_script "sim-pool takes over a claim whose process has exited" \
    "$sim_pool" acquire --owner delta --keep-data
if expect_status 0 \
    && expect_contains "$output" "$pool_one" "the output" \
    && expect_absent "$calls" "simctl clone" "the recorded calls" \
    && expect_absent "$calls" "simctl erase" "the recorded calls"; then
    pass
fi

pool_one_clone="A0000000-0000-4000-8000-000000000004"
OPENHIKES_SIM_POOL_TTL_MINUTES=0 STUB_CLONED_UDID="$pool_one_clone" \
    run_script "sim-pool takes over a claim left idle past its lease" \
    "$sim_pool" acquire --owner epsilon
if expect_status 0 \
    && expect_contains "$output" "$pool_one_clone" "the output" \
    && expect_contains "$calls" "simctl delete $pool_one" "the recorded calls"; then
    pass
fi
pool_one="$pool_one_clone"

# Neither device has a claim, but each has a run on it: a process naming Pool
# 1's UDID — `bash -c` puts it on its own command line as `$0`, and it waits on
# a pipe this suite closes rather than on a duration — and a live
# Scripts/run-ui-tests.sh lock on Pool 2.
holder_fifo="$work/holder.fifo"
mkfifo "$holder_fifo"
bash -c 'read -r _ < "$1"' "$pool_one" "$holder_fifo" & holder_pid=$!
rm -f "$OPENHIKES_SIM_POOL_DIR"/*.claim
mkdir -p "$OPENHIKES_UI_TEST_LOCK_DIR/$pool_two.lock"
printf '%s\n' "$$" > "$OPENHIKES_UI_TEST_LOCK_DIR/$pool_two.lock/pid"
OPENHIKES_SIM_POOL_MAX=2 \
    run_script "sim-pool never hands out a device a run is using" \
    "$sim_pool" acquire --owner zeta
echo > "$holder_fifo"
wait "$holder_pid" 2>/dev/null || true
rm -rf "$OPENHIKES_UI_TEST_LOCK_DIR/$pool_two.lock"
if expect_status 1 \
    && expect_contains "$output" "busy" "the status it printed" \
    && expect_absent "$calls" "simctl clone" "the recorded calls" \
    && expect_absent "$calls" "simctl delete" "the recorded calls" \
    && expect_absent "$calls" "simctl erase" "the recorded calls"; then
    pass
fi

mkdir "$OPENHIKES_UI_TEST_LOCK_DIR/$pool_two.lock"
run_script "sim-pool reads a UI test lock that names no process yet as held" \
    "$sim_pool" status
rmdir "${OPENHIKES_UI_TEST_LOCK_DIR:?}/${pool_two:?}.lock"
if expect_status 0 \
    && expect_contains "$output" "OpenHikes Pool 2  $pool_two  Shutdown busy" "the status"; then
    pass
fi

run_script "sim-pool prune keeps the lowest free devices and deletes the rest" \
    "$sim_pool" prune --keep 1
if expect_status 0 \
    && expect_contains "$calls" "simctl delete $pool_two" "the recorded calls" \
    && expect_absent "$calls" "simctl delete $pool_one" "the recorded calls" \
    && expect_absent "$calls" "simctl delete $pool_template" "the recorded calls"; then
    pass
fi

run_script "sim-pool refuses to adopt a booted simulator" \
    "$sim_pool" adopt "iPhone 18 Pro"
if expect_status 1 \
    && expect_contains "$output" "only an idle, shut-down simulator" "the error" \
    && expect_absent "$calls" "simctl rename" "the recorded calls"; then
    pass
fi

# Idle and shut down, which is everything adopt asks of a device — and the one
# simulator whose loss would cost the next hand-off its download again.
run_script "sim-pool refuses to adopt a template" \
    "$sim_pool" adopt "$pool_template_name"
if expect_status 1 \
    && expect_contains "$output" "is a template the pool clones from" "the error" \
    && expect_absent "$calls" "simctl rename" "the recorded calls"; then
    pass
fi

# A refresh age of no days makes the template due, which a week does for real.
pool_one_clone="A0000000-0000-4000-8000-000000000005"
OPENHIKES_SIM_TEMPLATE_REFRESH_DAYS=0 STUB_CLONED_UDID="$pool_one_clone" \
    run_script "sim-pool refreshes a template that is due before cloning it" \
    "$sim_pool" acquire --owner eta
refreshed_at="$(call_line "simctl bootstatus $pool_template -b")"
settled_at="$(call_line "simctl shutdown $pool_template")"
cloned_at="$(call_line "simctl clone $pool_template OpenHikes Pool 1 (replacing)")"
if expect_status 0 \
    && expect_contains "$output" "Refreshing $pool_template_name" "the output" \
    && expect_contains "$output" "$pool_one_clone" "the output" \
    && expect_absent "$calls" "simctl create" "the recorded calls"; then
    if (( refreshed_at > 0 && refreshed_at < settled_at && settled_at < cloned_at )); then
        pass
    else
        fail "expected boot, shutdown, then clone — got lines $refreshed_at, $settled_at, $cloned_at" "$calls"
    fi
fi
pool_one="$pool_one_clone"
pool_step release --owner eta || true

# A refresh still downloading at its deadline leaves the template it started
# from, which has settled before: the device is cloned from it as it is, not
# erased into the download the template exists to save.
asset_jobs_table "$pool_template" 2
pool_one_clone="A0000000-0000-4000-8000-000000000006"
OPENHIKES_SIM_TEMPLATE_REFRESH_DAYS=0 OPENHIKES_SIM_TEMPLATE_SETTLE_SECONDS=0 \
STUB_CLONED_UDID="$pool_one_clone" \
    run_script "sim-pool clones a template whose refresh runs out of time" \
    "$sim_pool" acquire --owner theta
if expect_status 0 \
    && expect_contains "$output" "still catching up" "the output" \
    && expect_contains "$output" "$pool_one_clone" "the output" \
    && expect_contains "$calls" "simctl shutdown $pool_template" "the recorded calls" \
    && expect_contains "$calls" "simctl clone $pool_template OpenHikes Pool 1 (replacing)" "the recorded calls" \
    && expect_absent "$calls" "simctl erase" "the recorded calls"; then
    pass
fi
pool_one="$pool_one_clone"
pool_step release --owner theta || true

# A template that has never settled and is still downloading at its deadline is
# no template: the device is erased rather than not handed out.
rm -f "$OPENHIKES_SIM_TEMPLATE_DIR/$pool_template.settled"
OPENHIKES_SIM_TEMPLATE_SETTLE_SECONDS=0 \
    run_script "sim-pool erases as before when no template settles" \
    "$sim_pool" acquire --owner iota
if expect_status 0 \
    && expect_contains "$output" "still downloading" "the output" \
    && expect_contains "$output" "Without a template" "the output" \
    && expect_contains "$calls" "simctl shutdown $pool_template" "the recorded calls" \
    && expect_contains "$calls" "simctl erase $pool_one" "the recorded calls" \
    && expect_absent "$calls" "simctl clone" "the recorded calls"; then
    pass
fi

# Both locks an acquire takes, the pool's and the templates', left by a run
# that was killed holding them.
true & dead_pid=$!
wait "$dead_pid"
for lock in "$OPENHIKES_SIM_POOL_DIR/.lock" "$OPENHIKES_SIM_TEMPLATE_DIR/.lock"; do
    mkdir "$lock"
    printf '%s\n' "$dead_pid" > "$lock/pid"
done
touch "$OPENHIKES_SIM_TEMPLATE_DIR/$pool_template.settled"
pool_step release --owner iota || true
pool_one_clone="A0000000-0000-4000-8000-000000000007"
STUB_CLONED_UDID="$pool_one_clone" \
    run_script "sim-pool takes over the locks of a run that was killed" \
    "$sim_pool" acquire --owner kappa
if expect_status 0 \
    && expect_contains "$output" "$pool_one_clone" "the output" \
    && expect_contains "$calls" "simctl clone $pool_template" "the recorded calls"; then
    if [[ -e "$OPENHIKES_SIM_POOL_DIR/.lock" || -e "$OPENHIKES_SIM_TEMPLATE_DIR/.lock" ]]; then
        fail "a lock outlived the acquire"
    else
        pass
    fi
fi

# What acquires stopped partway leave: two clones for Pool 1, which is still
# there, and two for Pool 2, which is not. One of them has a claim of the
# caller's own, whose process has exited. A clone somebody is using and the
# clones of other devices are none of the pool's to clear.
leftover() { printf 'A0000000-0000-4000-8000-00000000020%s' "$1"; }
printf 'owner=phi\npid=%s\nstarted=\nclaimed=0\n' "$dead_pid" > "$OPENHIKES_SIM_POOL_DIR/$(leftover 1).claim"
printf 'owner=upsilon\npid=%s\nstarted=\nclaimed=0\n' "$$" > "$OPENHIKES_SIM_POOL_DIR/$(leftover 5).claim"
for command in "prune --owner phi --keep 5" "acquire --owner phi --keep-data"; do
    cat > "$work/devices-leftovers.txt" <<EOF
== Devices ==
-- iOS 27.0 --
    OpenHikes Pool 1 ($(leftover 0)) (Shutdown)
    OpenHikes Pool 1 (replacing) ($(leftover 1)) (Shutdown)
    OpenHikes Pool 1 (replacing) ($(leftover 2)) (Booted)
    OpenHikes Pool 2 (replacing) ($(leftover 3)) (Shutdown)
    OpenHikes Pool 2 (replacing) ($(leftover 4)) (Shutdown)
    OpenHikes Pool 3 (replacing) ($(leftover 5)) (Booted)
    OpenHikes iPad 1 (replacing) ($(leftover 6)) (Shutdown)
    OpenHikes Pool iPad 1 (replacing) ($(leftover 7)) (Shutdown)
EOF
    # shellcheck disable=SC2086 # the command and its options
    STUB_DEVICES="$work/devices-leftovers.txt" \
        run_script "sim-pool ${command%% *} ends the replacements that stopped acquires left" \
        "$sim_pool" $command
    if expect_status 0; then
        left="$(sed 's/^ *//;s/ *$//' "$work/devices-leftovers.txt")"
        expected="== Devices ==
-- iOS 27.0 --
OpenHikes Pool 1 ($(leftover 0)) (Shutdown)
OpenHikes Pool 2 ($(leftover 3)) (Shutdown)
OpenHikes Pool 3 (replacing) ($(leftover 5)) (Booted)
OpenHikes iPad 1 (replacing) ($(leftover 6)) (Shutdown)
OpenHikes Pool iPad 1 (replacing) ($(leftover 7)) (Shutdown)"
        if [[ "$left" == "$expected" ]]; then
            pass
        else
            fail "left other devices than expected" "$left"
        fi
    fi
done

# A Pool 1 whose replacement prune cannot end, each in its own way: the clone
# cannot be renamed and is deleted instead, it cannot be deleted either, and the
# list that would say whether the old device is gone cannot be read.
leftovers="$work/devices-leftovers.txt"
leftover_fixture() {
    printf '== Devices ==\n-- iOS 27.0 --\n%s    OpenHikes Pool 1 (replacing) (%s) (Shutdown)\n' \
        "$1" "$(leftover 8)" > "$leftovers"
}
leftover_fixture ""
STUB_DEVICES="$leftovers" STUB_RENAME_FAILS=1 \
    run_script "sim-pool prune deletes a clone that cannot take the name of a device that is gone" \
    "$sim_pool" prune --owner phi --keep 5
if expect_status 0 && expect_absent "$(cat "$leftovers")" "$(leftover 8)" "the devices"; then
    pass
fi

leftover_fixture ""
STUB_DEVICES="$leftovers" STUB_RENAME_FAILS=1 STUB_DELETE_FAILS="$(leftover 8)" \
    run_script "sim-pool prune fails when it leaves a clone behind" \
    "$sim_pool" prune --owner phi --keep 5
if expect_status 1 \
    && expect_contains "$output" "could not clear $(leftover 8)" "the error"; then
    pass
fi

leftover_fixture "    OpenHikes Pool 1 ($(leftover 0)) (Shutdown)
"
STUB_DEVICES="$leftovers" STUB_LISTS_BEFORE_FAILING=1 \
    run_script "sim-pool prune does not take a list it cannot read for a device that is gone" \
    "$sim_pool" prune --owner phi --keep 5
if expect_status 1 \
    && expect_absent "$calls" "simctl rename" "the recorded calls" \
    && expect_absent "$calls" "simctl delete" "the recorded calls"; then
    pass
fi

# Two runs meet an acquire that has its clone and has not renamed it, which is
# when it lets go of the template lock: `rm` is a stub that then starts the
# script STUB_ONCE_CLONED names, once.
cat > "$stub_bin/rm" <<'STUB'
#!/usr/bin/env bash
/bin/rm "$@" || exit
if [[ -n "${STUB_ONCE_CLONED:-}" && "${!#}" == "$OPENHIKES_SIM_TEMPLATE_DIR/.lock" ]]; then
    once_cloned="$STUB_ONCE_CLONED"
    unset STUB_ONCE_CLONED
    "$once_cloned"
fi
exit 0
STUB

# The first kills it. What it leaves is then exactly what it had done, for a
# later run to end: nothing of the acquire goes on without its lock.
cat > "$work/kill-the-acquire" <<'STUB'
#!/usr/bin/env bash
kill -9 "$(cat "$OPENHIKES_SIM_POOL_DIR/.lock/pid")"
STUB
chmod +x "$stub_bin/rm" "$work/kill-the-acquire"
pool_step release --owner kappa || true
stopped_clone="A0000000-0000-4000-8000-00000000000b"
STUB_CLONED_UDID="$stopped_clone" STUB_ONCE_CLONED="$work/kill-the-acquire" \
    run_script "sim-pool replaces nothing once the acquire is killed" \
    "$sim_pool" acquire --owner sigma
if expect_status 137 \
    && expect_contains "$calls" "simctl clone $pool_template OpenHikes Pool 1 (replacing)" "the recorded calls" \
    && expect_absent "$calls" "simctl delete" "the recorded calls" \
    && expect_absent "$calls" "simctl rename" "the recorded calls"; then
    pass
fi
run_script "sim-pool prune clears the clone of an acquire that was killed" \
    "$sim_pool" prune --owner sigma --keep 5
if expect_status 0 \
    && expect_contains "$calls" "simctl delete $stopped_clone" "the recorded calls" \
    && expect_absent "$calls" "simctl delete $pool_one" "the recorded calls"; then
    pass
fi

# The second is a prune, to which that clone looks the same as one left behind:
# only the pool lock says that it is not. The acquire goes on once the prune
# waits for that lock, which a stub of `sleep` notes, or has ended.
cat > "$work/start-a-prune" <<'STUB'
#!/usr/bin/env bash
{
    STUB_CALL_LOG="$STUB_SECOND_RUN_LOG.calls" "$STUB_SECOND_RUN" prune --owner rho --keep 5 \
        > "$STUB_SECOND_RUN_LOG" 2>&1
    printf 'exited %s\n' "$?" >> "$STUB_SECOND_RUN_LOG"
} > /dev/null 2>&1 &
until [[ -e "$STUB_SECOND_RUN_LOG.waited" ]] || grep -q '^exited' "$STUB_SECOND_RUN_LOG" 2>/dev/null; do
    /bin/sleep 0.1
done
STUB
cat > "$stub_bin/sleep" <<'STUB'
#!/usr/bin/env bash
[[ -z "${STUB_SECOND_RUN_LOG:-}" ]] || : > "$STUB_SECOND_RUN_LOG.waited"
exec /bin/sleep "$@"
STUB
chmod +x "$work/start-a-prune" "$stub_bin/sleep"
second_run_log="$work/second-prune.log"
pool_one_clone="A0000000-0000-4000-8000-000000000008"
STUB_CLONED_UDID="$pool_one_clone" STUB_ONCE_CLONED="$work/start-a-prune" \
STUB_SECOND_RUN="$sim_pool" STUB_SECOND_RUN_LOG="$second_run_log" \
    run_script "sim-pool leaves alone the clone that a running acquire is about to rename" \
    "$sim_pool" acquire --owner sigma
while [[ -e "$second_run_log" ]] && ! grep -q '^exited' "$second_run_log"; do sleep 0.1; done
rm -f "${stub_bin:?}/rm" "${stub_bin:?}/sleep"
if expect_status 0 \
    && expect_contains "$calls" "simctl rename $pool_one_clone OpenHikes Pool 1" "the acquire's calls" \
    && expect_contains "$(cat "$second_run_log")" "exited 0" "the prune" \
    && expect_contains "$(cat "$second_run_log.calls")" "simctl list devices" "the prune's calls" \
    && expect_absent "$(cat "$second_run_log.calls")" "$pool_one_clone" "the prune's calls"; then
    pass
fi
pool_one="$pool_one_clone"
pool_step release --owner sigma || true

# The old device is deleted by the time the rename can fail, so the acquire has
# to choose again, and here finds nothing to choose.
pool_one_clone="A0000000-0000-4000-8000-000000000009"
pool_made="A0000000-0000-4000-8000-00000000000a"
STUB_RENAME_FAILS=1 STUB_CLONED_UDID="$pool_one_clone" STUB_CREATED_UDID="$pool_made" \
    run_script "sim-pool hands out no clone that could not take its name" \
    "$sim_pool" acquire --owner tau
if expect_status 0 \
    && expect_contains "$calls" "simctl delete $pool_one" "the recorded calls" \
    && expect_contains "$calls" "simctl delete $pool_one_clone" "the recorded calls" \
    && expect_contains "$calls" "simctl create OpenHikes Pool 1 iPhone 18 Pro" "the recorded calls" \
    && expect_absent "$calls" "simctl erase" "the recorded calls"; then
    if [[ "$(printf '%s\n' "$output" | tail -n 1)" == "$pool_made" ]]; then
        pass
    else
        fail "did not end its output with the device's UDID" "$output"
    fi
fi

# A pool on the deployment floor: an older runtime pinned, which the newest
# that runs the same device type must not displace, under a prefix of its own.
floor_template="A0000000-0000-4000-8000-0000000000f1"
floor_one="A0000000-0000-4000-8000-000000000101"
cat > "$work/runtimes-floor.json" <<'EOF'
{"runtimes":[{"identifier":"com.apple.CoreSimulator.SimRuntime.iOS-18-6","supportedDeviceTypes":[{"name":"iPhone 16 Pro"}]},{"identifier":"com.apple.CoreSimulator.SimRuntime.iOS-27-0","supportedDeviceTypes":[{"name":"iPhone 16 Pro"},{"name":"iPhone 18 Pro"}]}]}
EOF
cat > "$work/devices-floor.txt" <<'EOF'
== Devices ==
-- iOS 18.6 --
EOF
asset_jobs_table "$floor_template" 0
STUB_RUNTIMES="$work/runtimes-floor.json" STUB_DEVICES="$work/devices-floor.txt" \
OPENHIKES_SIM_POOL_PREFIX="OpenHikes Floor" OPENHIKES_SIM_POOL_DEVICE_TYPE="iPhone 16 Pro" \
OPENHIKES_SIM_POOL_RUNTIME="com.apple.CoreSimulator.SimRuntime.iOS-18-6" \
STUB_CREATED_UDID="$floor_template" STUB_CLONED_UDID="$floor_one" \
    run_script "sim-pool builds a pinned runtime's template rather than the newest one's" \
    "$sim_pool" acquire --owner floor
if expect_status 0 \
    && expect_contains "$calls" \
        "simctl create OpenHikes Template (iPhone 16 Pro, iOS 18.6) iPhone 16 Pro com.apple.CoreSimulator.SimRuntime.iOS-18-6" \
        "the recorded calls" \
    && expect_contains "$calls" "simctl clone $floor_template OpenHikes Floor 1" "the recorded calls" \
    && expect_absent "$calls" "iOS-27-0" "the recorded calls"; then
    if [[ "$(printf '%s\n' "$output" | tail -n 1)" != "$floor_one" ]]; then
        fail "did not end its output with the device's UDID" "$output"
    else
        pass
    fi
fi
