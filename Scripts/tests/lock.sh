#!/usr/bin/env bash

source "$(dirname "${BASH_SOURCE[0]}")/support.sh"

# No lock is taken from a holder that is alive, or that has not written
# its PID yet. Asked of the function itself, since the pool waits two minutes.
for holder in "$$" ""; do
    held_lock="$work/held.lock"
    mkdir "$held_lock"
    [[ -z "$holder" ]] || printf '%s\n' "$holder" > "$held_lock/pid"
    run_script "take_lock leaves a lock held by $([[ -n "$holder" ]] && echo "a live process" || echo "a process it does not name yet")" \
        bash -c 'source "$1"; take_lock "$2" || { echo "held by [$lock_holder]"; exit 1; }' _ \
        "$repository_root/Scripts/lib/lock.sh" "$held_lock"
    if expect_status 1 && expect_contains "$output" "held by [$holder]" "the output"; then
        if [[ "$(cat "$held_lock/pid" 2>/dev/null || true)" == "$holder" && -d "$held_lock" ]]; then
            pass
        else
            fail "the holder's lock was changed"
        fi
    fi
    rm -rf "$held_lock"
done
