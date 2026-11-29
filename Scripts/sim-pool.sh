#!/usr/bin/env bash
#
# A small, numbered pool of iOS simulators that parallel sessions on this
# machine share instead of each creating their own.
#
# Every session that ran tests alongside another used to `simctl create` a
# device of its own — `OH-695`, `iPhone 18 Pro (698)`, … — because two runs
# cannot share a simulator (see AGENTS.md). Nothing ever deleted them, so the
# machine collected one per issue. The pool replaces that with devices named
# `OpenHikes Pool 1`, `OpenHikes Pool 2`, … and a claim per device:
#
#   udid="$(Scripts/sim-pool.sh acquire)"   # a free device, clean, booted, granted
#   xcodebuild test … -destination "platform=iOS Simulator,id=$udid"
#   Scripts/sim-pool.sh release             # shut it down, give it back
#
# `acquire` hands out the lowest-numbered free device, and makes one only
# when every existing one is held — never more than OPENHIKES_SIM_POOL_MAX
# (default 5), so the pool cannot grow into the hundred devices it replaces.
# Calling it again from the same owner returns the same device and renews the
# claim, which is why it is safe to run before every test command. So does
# calling it after a `release`, as long as nobody has taken the device since.
#
# ## Who holds a device, and when that stops being true
#
# A claim records an owner and, when there is one, the PID that has to stay
# alive for it to hold. Inside a Claude Code session the owner is the session
# id and the PID is Claude Code's own (CLAUDE_CODE_SESSION_ID, CLAUDE_PID), so a
# session that ends frees its device without having to say so. Not this
# script's `$PPID`: that is the one-shot shell the session ran the command in,
# gone the moment it returns. Outside a session the owner is the checkout's
# top-level path and there is no PID unless `--owner-pid` names one. A claim is
# stale — and the device free for the next caller — when any of these holds:
#
#   * its PID is gone, or is now a different process that reused the number
#     (the claim keeps the PID's start time and compares it);
#   * it has not been renewed for OPENHIKES_SIM_POOL_TTL_MINUTES (default 180)
#     *and* no running process names the device's UDID.
#
# A device is never handed out while a process names its UDID or
# Scripts/run-ui-tests.sh holds its device lock, claimed or not: that is a run
# already on it, and erasing under it is the failure this exists to prevent.
#
# ## Starting clean
#
# A device changing hands starts clean, because what the last owner left — an
# installed build, a granted permission, a simulated location still playing —
# is exactly what makes a test pass or fail for a reason that is not the code.
# Its own owner coming back keeps its data, and `--keep-data` keeps it anyway.
#
# Clean means a clone of the pool's template, not an erase: the device is
# deleted and a clone of `OpenHikes Template (<device type>, <runtime>)` takes
# its name, and its number, with a new UDID. A device the pool makes is a clone
# too. An erase cost 1.4 GB of downloads on the next boot; a clone costs none —
# Scripts/lib/simulator-templates.sh has the measurements, and settles the
# template the first time one is needed. A template that cannot be settled is
# reported, and the device is erased, or created, the way it was before
# templates.
#
# ## A pool on the deployment floor
#
# The pool runs the newest runtime that runs its device type, which is where
# every gate runs. OPENHIKES_SIM_POOL_RUNTIME pins an older one instead, for
# running the suites on the oldest release the app supports — see
# *Deployment floor* in AGENTS.md. A pinned pool wants a prefix and a device
# type of its own: an iPhone 18 Pro has no iOS 18, and devices of two
# runtimes under one prefix would swap runtimes as they changed hands.
#
# ## Granting
#
# Every device it hands out has the photo library granted to the app, clean or
# not. `PhotosLibraryReaderTests` asks the real PhotoKit for an asset, and on a
# device that has never answered, PhotoKit raises the permission alert on its
# own — over the unit tests' host app for the rest of the run, and again on the
# next run, because nothing ever answers it. Granted beforehand, the question is
# never asked. A grant to a bundle the device does not have yet survives the
# install `xcodebuild` makes (measured: the TCC row stays authorized and tccd
# logs no prompt), which a location grant does not — see
# Scripts/lib/screenshots.sh. The UI tests read a stubbed library and never
# notice either way.
#
# The grant is made on every acquire, a renewal by the same owner included, and
# `simctl privacy grant` terminates the app if it is running, even when the
# device already had the grant (measured on an iOS 27.2 pool device, with the
# app and with Safari). So the device comes back with its data, but an app
# launched on it from Xcode is closed, which is why the README's recording demo
# acquires once, before running the app. A test command loses nothing:
# `xcodebuild` launches the app afresh after the acquire.
#
# Exit status:
#   0  success (acquire prints the UDID on stdout, and nothing else)
#   1  failure: no free device and the pool is at its cap, or simctl failed
#   2  usage error

set -euo pipefail

script_directory="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/simulator.sh
source "$script_directory/lib/simulator.sh"
# shellcheck source=lib/simulator-templates.sh
source "$script_directory/lib/simulator-templates.sh"

pool_prefix="${OPENHIKES_SIM_POOL_PREFIX:-OpenHikes Pool}"
pool_max="${OPENHIKES_SIM_POOL_MAX:-5}"
ttl_minutes="${OPENHIKES_SIM_POOL_TTL_MINUTES:-180}"
device_type="${OPENHIKES_SIM_POOL_DEVICE_TYPE:-iPhone 18 Pro}"
pinned_runtime="${OPENHIKES_SIM_POOL_RUNTIME:-}"
app_bundle_id="tappium.com.OpenHikes"
claim_root="${OPENHIKES_SIM_POOL_DIR:-${HOME:-/tmp}/Library/Caches/OpenHikes/sim-pool}"
# Scripts/run-ui-tests.sh's own claims, read so the pool never hands out a
# device one of its runs is on. The same default and override it uses.
ui_test_lock_root="${OPENHIKES_UI_TEST_LOCK_DIR:-${HOME:-/tmp}/Library/Caches/OpenHikes/ui-test-locks}"

usage() {
    cat <<'EOF'
Usage: Scripts/sim-pool.sh <command> [options]

Commands:
  acquire              Claim a free pool simulator, replace it with a clean
                       clone if it changed hands, boot it, and print its UDID
  release              Shut down and give back the device this owner holds
  validate <udid>      Check an active claim and the configured device type
  status               List the pool's devices, who holds each, and the
                       templates they are cloned from
  template             Settle the pool's template now, or refresh it if it is
                       due — the one step that downloads, so it can be run
                       while on an unmetered connection
  adopt <name|udid>    Rename an idle iOS simulator into the pool
  prune                Delete free pool devices beyond the lowest --keep

Options:
  --owner <id>         Who the claim is for (default: the Claude Code session
                       id, else the checkout's top-level path)
  --owner-pid <pid>    A process whose exit ends the claim (default: Claude
                       Code's own PID inside a session, else none)
  --keep-data          acquire: keep the data of a device that changed hands
  --keep <n>           prune: how many free devices to keep (default 2)
  -h, --help           Show this help

Environment:
  OPENHIKES_SIM_POOL_MAX           Most devices the pool creates (default 5)
  OPENHIKES_SIM_POOL_TTL_MINUTES   Idle minutes before a claim lapses (180)
  OPENHIKES_SIM_POOL_DEVICE_TYPE   Device type created (iPhone 18 Pro)
  OPENHIKES_SIM_POOL_RUNTIME       Runtime identifier the devices run (the
                                   newest that runs the device type), for a
                                   pool on the deployment floor
  OPENHIKES_SIM_POOL_DIR           Where claims are recorded
  OPENHIKES_SIM_POOL_PREFIX        The devices' name before their number
                                   (OpenHikes Pool); another prefix is
                                   another pool, for trying out this script
  OPENHIKES_SIM_TEMPLATE_REFRESH_DAYS  Days before a template is booted
                                   again to catch up (7)
  OPENHIKES_SIM_TEMPLATE_SETTLE_SECONDS  Longest a template's downloads may
                                   take before it is given up on (1800)
EOF
}

command_name=""
owner=""
owner_pid=""
keep_data=false
keep_free=2
adopt_target=""
validate_target=""

require_value() {
    if [[ -z "${2:-}" ]]; then
        echo "$1 needs a value." >&2
        exit 2
    fi
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        -h|--help) usage; exit 0 ;;
        --owner) require_value "$1" "${2:-}"; owner="$2"; shift 2 ;;
        --owner-pid)
            require_value "$1" "${2:-}"
            if ! [[ "$2" =~ ^[0-9]+$ ]] || ! kill -0 "$2" 2>/dev/null; then
                echo "--owner-pid takes the PID of a running process, not '$2'." >&2
                exit 2
            fi
            owner_pid="$2"; shift 2 ;;
        --keep-data) keep_data=true; shift ;;
        --keep)
            require_value "$1" "${2:-}"
            if ! [[ "$2" =~ ^[0-9]+$ ]]; then
                echo "--keep takes a whole number, not '$2'." >&2
                exit 2
            fi
            keep_free="$2"; shift 2 ;;
        acquire|release|status|template|prune)
            if [[ -n "$command_name" ]]; then echo "One command at a time." >&2; exit 2; fi
            command_name="$1"; shift ;;
        adopt)
            if [[ -n "$command_name" ]]; then echo "One command at a time." >&2; exit 2; fi
            require_value "$1" "${2:-}"
            command_name="adopt"; adopt_target="$2"; shift 2 ;;
        validate)
            if [[ -n "$command_name" ]]; then echo "One command at a time." >&2; exit 2; fi
            require_value "$1" "${2:-}"
            command_name="validate"; validate_target="$2"; shift 2 ;;
        *) echo "Unknown argument: $1" >&2; usage >&2; exit 2 ;;
    esac
done

if [[ -z "$command_name" ]]; then
    usage >&2
    exit 2
fi
if ! [[ "$pool_max" =~ ^[1-9][0-9]*$ && "$ttl_minutes" =~ ^[0-9]+$ ]]; then
    echo "OPENHIKES_SIM_POOL_MAX must be at least 1 and OPENHIKES_SIM_POOL_TTL_MINUTES a whole number." >&2
    exit 2
fi

if [[ -z "$owner" ]]; then
    if [[ -n "${CLAUDE_CODE_SESSION_ID:-}" ]]; then
        owner="$CLAUDE_CODE_SESSION_ID"
        if [[ -z "$owner_pid" ]]; then owner_pid="${CLAUDE_PID:-}"; fi
    else
        owner="$(git -C "$PWD" rev-parse --show-toplevel 2>/dev/null || pwd)"
    fi
fi

mkdir -p "$claim_root"

# MARK: The pool's devices

# `udid<TAB>state<TAB>number`, one per pool device, lowest number first.
pool_devices() {
    simulator_devices \
        | awk -F'\t' -v prefix="$pool_prefix" '
            index($3, prefix " ") == 1 {
                number = substr($3, length(prefix) + 2)
                if (number ~ /^[0-9]+$/) print $1 "\t" $2 "\t" number
            }' \
        | sort -t "$(printf '\t')" -k3,3n
}

# The lowest number no pool device is using, so a pruned gap is refilled
# before the pool grows past it.
next_free_number() {
    local numbers="$1" candidate=1
    while printf '%s\n' "$numbers" | grep -qx "$candidate"; do
        candidate=$((candidate + 1))
    done
    printf '%s\n' "$candidate"
}

# MARK: Claims

claim_file() { printf '%s/%s.claim\n' "$claim_root" "$1"; }

claim_field() {
    local file="$1" key="$2"
    sed -n "s/^$key=//p" "$file" 2>/dev/null | head -n 1
}

# When a process started, as `ps` prints it; empty for one that is gone.
process_started() {
    [[ -n "$1" ]] || return 0
    ps -o lstart= -p "$1" 2>/dev/null | sed 's/^ *//;s/ *$//'
}

write_claim() {
    local udid="$1"
    printf 'owner=%s\npid=%s\nstarted=%s\nclaimed=%s\n' \
        "$owner" "$owner_pid" "$(process_started "$owner_pid")" "$(date +%s)" \
        > "$(claim_file "$udid")"
}

# Whether the claim's PID is still the process that made it.
claim_pid_alive() {
    local file="$1" pid
    pid="$(claim_field "$file" pid)"
    [[ -n "$pid" ]] || return 0
    kill -0 "$pid" 2>/dev/null || return 1
    local started
    started="$(claim_field "$file" started)"
    [[ -z "$started" || "$(process_started "$pid")" == "$started" ]]
}

# Whether a running process other than this script names the UDID — an
# `xcodebuild -destination id=…`, a `simctl` call, a UI-test clone's parent.
#
# Not `pgrep -f`: every subshell of this script carries its command line, so
# `adopt <udid>` would find itself. The UDID reaches `awk` through the
# environment for the same reason — as an argument, `awk` would match itself.
process_names() {
    ps -Axo command= 2>/dev/null \
        | POOL_UDID="$1" awk 'index($0, ENVIRON["POOL_UDID"]) && !/sim-pool\.sh/ { found = 1 } END { exit !found }'
}

# Whether Scripts/run-ui-tests.sh holds the device through a live process.
ui_test_run_holds() {
    local pid
    pid="$(cat "$ui_test_lock_root/$1.lock/pid" 2>/dev/null || true)"
    [[ -n "$pid" ]] && kill -0 "$pid" 2>/dev/null
}

# Minutes since the claim was written or renewed.
claim_age_minutes() {
    local modified
    modified="$(stat -f %m "$1" 2>/dev/null || echo 0)"
    echo $(( ($(date +%s) - modified) / 60 ))
}

# Prints `mine`, `held`, `busy` or `free` for a device. `busy` is a device in
# use with no live claim — a run that never asked the pool — and is as
# untouchable as a held one.
#
# A released claim is kept rather than deleted, with `released=` in it, so the
# device still knows who had it last. To everyone else it is free. To that
# owner it is still `mine` — nobody has used it since, so there is nothing to
# clean — unless something has started using it in the meantime.
device_standing() {
    local udid="$1" file
    file="$(claim_file "$udid")"
    if [[ -f "$file" ]]; then
        local holder released
        holder="$(claim_field "$file" owner)"
        released="$(claim_field "$file" released)"
        if [[ -z "$released" ]]; then
            if [[ "$holder" == "$owner" ]]; then
                echo mine
                return
            fi
            local alive=true
            if ! claim_pid_alive "$file"; then
                alive=false
            elif (( $(claim_age_minutes "$file") >= ttl_minutes )) && ! process_names "$udid"; then
                alive=false
            fi
            if [[ "$alive" == true ]]; then
                echo held
                return
            fi
        fi
    fi
    if process_names "$udid" || ui_test_run_holds "$udid"; then
        echo busy
    elif [[ -f "$file" && -n "${released:-}" && "${holder:-}" == "$owner" ]]; then
        echo mine
    else
        echo free
    fi
}

# MARK: The critical section

# One `acquire` at a time across every session, so two started together cannot
# both read a device as free and both take it. `mkdir` because it is one atomic
# step; the PID inside lets a lock left by a killed run be taken over rather
# than wedge the pool.
pool_lock="$claim_root/.lock"

take_pool_lock() {
    local waited=0
    until mkdir "$pool_lock" 2>/dev/null; do
        local holder
        holder="$(cat "$pool_lock/pid" 2>/dev/null || true)"
        if [[ -n "$holder" ]] && ! kill -0 "$holder" 2>/dev/null; then
            rm -rf "$pool_lock"
            continue
        fi
        # Polling the lock itself — the thing being waited on — rather than
        # sleeping a guess. A holder only ever creates one device inside it.
        if (( waited >= 1200 )); then
            echo "Timed out waiting for the pool lock held by pid ${holder:-unknown}." >&2
            exit 1
        fi
        sleep 0.1
        waited=$((waited + 1))
    done
    printf '%s\n' "$$" > "$pool_lock/pid"
    trap 'rm -rf "$pool_lock"' EXIT
}

release_pool_lock() {
    rm -rf "$pool_lock"
    trap - EXIT
}

# MARK: Commands

validate() {
    local file device_identifier expected
    if ! pool_devices | cut -f1 | grep -Fxq -- "$validate_target"; then
        echo "$validate_target is not a device in the $pool_prefix pool." >&2
        return 1
    fi
    file="$(claim_file "$validate_target")"
    if [[ ! -f "$file" || "$(claim_field "$file" owner)" != "$owner" \
        || -n "$(claim_field "$file" released)" ]] || ! claim_pid_alive "$file"; then
        echo "$validate_target needs an active pool claim owned by $owner." >&2
        return 1
    fi
    if (( $(claim_age_minutes "$file") >= ttl_minutes )) && ! process_names "$validate_target"; then
        echo "$validate_target has an expired pool claim; acquire it again first." >&2
        return 1
    fi
    expected="$(simulator_device_type_identifier "$device_type")"
    if [[ -z "$expected" ]]; then
        echo "$validate_target cannot be checked: simctl lists no device type named $device_type." >&2
        return 1
    fi
    device_identifier="$(/usr/bin/plutil -extract deviceType raw -o - \
        "$template_devices_root/$validate_target/device.plist" 2>/dev/null || true)"
    if [[ "$device_identifier" != "$expected" ]]; then
        echo "$validate_target is ${device_identifier:-an unknown device type}; expected $device_type." >&2
        return 1
    fi
    if ui_test_run_holds "$validate_target"; then
        echo "$validate_target is in use by a UI test run." >&2
        return 1
    fi
}

# The UDID of the settled template every pool device is cloned from, settling
# it first if it needs it.
pool_template() {
    local runtime="$pinned_runtime"
    [[ -n "$runtime" ]] || runtime="$(newest_simulator_runtime iOS "$device_type")"
    if [[ -z "$runtime" ]]; then
        echo "No iOS simulator runtime installed to build a template on." >&2
        return 1
    fi
    simulator_template "$device_type" "$runtime"
}

acquire() {
    local devices chosen chosen_state chosen_name changed_hands
    local template="" template_failed=false clone clone_status
    while :; do
        take_pool_lock
        devices="$(pool_devices)"
        chosen=""; chosen_state=""; chosen_name=""; changed_hands=false

        # Your own device first, so a second call is a renewal and not a
        # second device; then the lowest-numbered free one.
        local udid state number standing
        while IFS=$'\t' read -r udid state number; do
            [[ -n "$udid" ]] || continue
            if [[ "$(device_standing "$udid")" == mine ]]; then
                chosen="$udid"; chosen_state="$state"; chosen_name="$pool_prefix $number"
                break
            fi
        done <<< "$devices"
        if [[ -z "$chosen" ]]; then
            while IFS=$'\t' read -r udid state number; do
                [[ -n "$udid" ]] || continue
                standing="$(device_standing "$udid")"
                if [[ "$standing" == free ]]; then
                    chosen="$udid"; chosen_state="$state"; chosen_name="$pool_prefix $number"
                    changed_hands=true
                    break
                fi
            done <<< "$devices"
        fi

        if [[ -z "$chosen" ]]; then
            local count
            count="$(printf '%s\n' "$devices" | grep -c . || true)"
            if (( count >= pool_max )); then
                release_pool_lock
                echo "Every pool simulator is in use and the pool is at its cap of $pool_max." >&2
                status >&2
                echo "Release one (Scripts/sim-pool.sh release from its owner), wait for a run" >&2
                echo "to finish, or raise OPENHIKES_SIM_POOL_MAX." >&2
                exit 1
            fi
            chosen_name="$pool_prefix $(next_free_number "$(printf '%s\n' "$devices" | cut -f3)")"
        fi

        # A device to make, or one changing hands, is a clone of the template.
        # Settling a template can take minutes, so it is never done under the
        # pool lock: the lock is let go, the template settled, and the choice
        # made again, since the pool may have moved on in the meantime. The
        # template settled here is then used as it is — asking again whether
        # it is due a refresh is how an acquire would refresh it forever.
        local needs_clean=false
        if [[ -z "$chosen" || ( "$changed_hands" == true && "$keep_data" == false ) ]]; then
            needs_clean=true
        fi
        if [[ "$needs_clean" == true && "$template_failed" == false && -z "$template" ]]; then
            release_pool_lock
            if ! template="$(pool_template)"; then
                template=""
                template_failed=true
                echo "Without a template, $chosen_name is made the way it was before templates, and its first boot downloads about 1.4 GB." >&2
            fi
            continue
        fi

        if [[ "$needs_clean" == true && -n "$template" ]]; then
            clone_status=0
            if [[ -z "$chosen" ]]; then
                echo "Cloning $chosen_name from the template." >&2
                clone="$(clone_simulator_template "$template" "$chosen_name" --no-wait)" || clone_status=$?
            else
                echo "Replacing $chosen_name with a clean clone of the template for its new owner." >&2
                clone="$(replace_simulator_with_clone "$chosen" "$template" "$chosen_name" --no-wait)" \
                    || clone_status=$?
            fi
            if (( clone_status == 2 )); then
                # Somebody started refreshing the template a moment ago; wait
                # for it outside the pool lock, as above.
                release_pool_lock
                template=""
                continue
            fi
            if (( clone_status == 0 )); then
                [[ -z "$chosen" ]] || rm -f "$(claim_file "$chosen")"
                chosen="$clone"; chosen_state="Shutdown"; changed_hands=false
            else
                template_failed=true
            fi
        fi
        break
    done

    if [[ -z "$chosen" ]]; then
        echo "Creating $chosen_name ($device_type)." >&2
        if ! chosen="$(xcrun simctl create "$chosen_name" "$device_type" ${pinned_runtime:+"$pinned_runtime"})" \
            || [[ -z "$chosen" ]]; then
            release_pool_lock
            echo "simctl could not create '$chosen_name' as a '$device_type'." >&2
            exit 1
        fi
        chosen_state="Shutdown"
    fi

    write_claim "$chosen"
    release_pool_lock

    if [[ "$changed_hands" == true && "$keep_data" == false ]]; then
        echo "Erasing $chosen for its new owner." >&2
        if [[ "$chosen_state" != "Shutdown" ]]; then
            xcrun simctl shutdown "$chosen" >/dev/null 2>&1 || true
        fi
        xcrun simctl erase "$chosen" >&2
    fi
    # `-b` boots it if it is not up and returns once it is usable, which is the
    # boot AGENTS.md makes part of every test command. Its once-a-second
    # progress is only worth reading when the boot failed.
    local boot_log
    if ! boot_log="$(xcrun simctl bootstatus "$chosen" -b 2>&1)"; then
        printf '%s\n' "$boot_log" >&2
        echo "$chosen did not boot." >&2
        exit 1
    fi
    # After the boot, because `simctl privacy` needs a running device; see
    # "Granting" above for why.
    if ! xcrun simctl privacy "$chosen" grant photos "$app_bundle_id" >&2; then
        echo "Could not grant the photo library on $chosen." >&2
        exit 1
    fi
    printf '%s\n' "$chosen"
}

release() {
    local devices released=0 udid state number
    devices="$(pool_devices)"
    while IFS=$'\t' read -r udid state number; do
        [[ -n "$udid" ]] || continue
        local file
        file="$(claim_file "$udid")"
        [[ -f "$file" && "$(claim_field "$file" owner)" == "$owner" ]] || continue
        [[ -z "$(claim_field "$file" released)" ]] || continue
        # Kept, marked released, so a later `acquire` from this owner can tell
        # the device is still as it left it — see `device_standing`.
        printf 'owner=%s\nreleased=%s\n' "$owner" "$(date +%s)" > "$file"
        if [[ "$state" != "Shutdown" ]]; then
            xcrun simctl shutdown "$udid" >/dev/null 2>&1 || true
        fi
        echo "Released $pool_prefix $number ($udid)." >&2
        released=$((released + 1))
    done <<< "$devices"
    if (( released == 0 )); then
        echo "$owner holds no pool simulator." >&2
    fi
}

status() {
    local devices udid state number name
    devices="$(pool_devices)"
    if [[ -z "$devices" ]]; then
        echo "The pool is empty; the first acquire creates $pool_prefix 1."
    fi
    while IFS=$'\t' read -r udid state number; do
        [[ -n "$udid" ]] || continue
        local standing file detail=""
        standing="$(device_standing "$udid")"
        file="$(claim_file "$udid")"
        if [[ -f "$file" && -n "$(claim_field "$file" released)" ]]; then
            detail="  released by $(claim_field "$file" owner) $(claim_age_minutes "$file")m ago"
        elif [[ -f "$file" && ( "$standing" == held || "$standing" == mine ) ]]; then
            detail="  $(claim_field "$file" owner), renewed $(claim_age_minutes "$file")m ago"
        fi
        printf '%s %s  %s  %-8s %s%s\n' "$pool_prefix" "$number" "$udid" "$state" "$standing" "$detail"
    done <<< "$devices"
    while IFS=$'\t' read -r udid state name; do
        [[ -n "$udid" ]] || continue
        local marker detail="not settled"
        marker="$(template_marker "$udid")"
        if [[ -f "$marker" ]]; then
            detail="settled $(( ($(date +%s) - $(stat -f %m "$marker")) / 86400 ))d ago"
        fi
        printf '%s  %s  %-8s %s\n' "$name" "$udid" "$state" "$detail"
    done < <(simulator_devices | awk -F'\t' -v prefix="$template_prefix (" 'index($3, prefix) == 1')
}

template() {
    pool_template >/dev/null
}

adopt() {
    take_pool_lock
    local udid state
    udid="$(resolve_simulator_udid "$adopt_target")" || { release_pool_lock; exit 1; }
    state="$(simulator_devices | awk -F'\t' -v udid="$udid" '$1 == udid { print $2 }')"
    if simulator_devices | awk -F'\t' -v udid="$udid" -v prefix="$template_prefix (" \
        '$1 == udid && index($3, prefix) == 1 { found = 1 } END { exit !found }'; then
        release_pool_lock
        echo "$adopt_target is a template the pool clones from, not a device to hand out." >&2
        exit 1
    fi
    if [[ "$state" != "Shutdown" ]] || process_names "$udid" || ui_test_run_holds "$udid"; then
        release_pool_lock
        echo "$adopt_target is $state or in use; only an idle, shut-down simulator is adopted." >&2
        exit 1
    fi
    local devices name
    devices="$(pool_devices)"
    if printf '%s\n' "$devices" | cut -f1 | grep -qx "$udid"; then
        release_pool_lock
        echo "$adopt_target is already in the pool." >&2
        return
    fi
    name="$pool_prefix $(next_free_number "$(printf '%s\n' "$devices" | cut -f3)")"
    xcrun simctl rename "$udid" "$name"
    # Its contents belong to whoever made it, so it joins as a device that
    # changes hands on its first acquire, and is replaced with a clone then.
    rm -f "$(claim_file "$udid")"
    release_pool_lock
    echo "Adopted $adopt_target as $name." >&2
}

prune() {
    take_pool_lock
    local devices kept=0 udid state number
    devices="$(pool_devices)"
    while IFS=$'\t' read -r udid state number; do
        [[ -n "$udid" ]] || continue
        [[ "$(device_standing "$udid")" == free ]] || continue
        if (( kept < keep_free )); then
            kept=$((kept + 1))
            continue
        fi
        if [[ "$state" != "Shutdown" ]]; then
            xcrun simctl shutdown "$udid" >/dev/null 2>&1 || true
        fi
        xcrun simctl delete "$udid"
        rm -f "$(claim_file "$udid")"
        echo "Deleted $pool_prefix $number ($udid)." >&2
    done <<< "$devices"
    release_pool_lock
}

"$command_name"
