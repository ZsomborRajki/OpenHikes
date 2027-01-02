#!/usr/bin/env bash
#
# A lock between processes: a directory with its holder's PID in `pid`, sourced
# by Scripts/run-ui-tests.sh, Scripts/sim-pool.sh, Scripts/offline-countries.sh
# and Scripts/lib/simulator-templates.sh. Not executable on its own.
#
# Sessions in other checkouts take the same locks with their own copy of this,
# so the directory, the file's name and the bare PID in it stay as they are.

# `take_lock <directory> [<seconds>]`: takes the lock, waiting that long for it
# (0 by default). Returns 1 when it could not, with the PID that holds it in
# `lock_holder`, empty when the lock names none. The caller lets go by removing
# the directory.
#
# `mkdir` because making a directory is one atomic step, and failing to is how
# the second process finds out. The PID lets a lock whose holder was killed be
# taken over. A lock with no PID is held: its holder is between the two steps.
#
# `lockf` has takeovers wait for each other, and the PID is read again inside
# it: two waiters can have read the same dead one, and the first may hold the
# lock by the time the second would remove it. The kernel lets go of it when its
# process ends, so the `.takeover` file it leaves beside the lock holds nobody up.
#
# The PID goes from inside the directory, never by its path: an earlier copy of
# this takes over without `lockf`, and the path can be its live lock by then. A
# signal between the two removals would leave a lock with no PID.
take_lock() {
    local lock="$1" wait_seconds="${2:-0}" waited=0
    lock_holder=""
    until mkdir "$lock" 2>/dev/null; do
        lock_holder="$(cat "$lock/pid" 2>/dev/null || true)"
        if [[ -n "$lock_holder" ]] && ! kill -0 "$lock_holder" 2>/dev/null; then
            if lockf -k "$lock.takeover" bash -c \
                'trap "" HUP INT TERM; (cd "$1" && [[ "$(cat pid)" == "$2" ]] && rm pid) && rmdir "$1"' _ \
                "$lock" "$lock_holder" 2>/dev/null; then
                continue
            fi
            lock_holder="$(cat "$lock/pid" 2>/dev/null || true)"
        fi
        # Polling the lock itself, the thing being waited on, rather than
        # sleeping a guess at how long its holder takes.
        (( waited < wait_seconds * 10 )) || return 1
        sleep 0.1
        waited=$((waited + 1))
    done
    # Left without a PID, it would be held for good.
    printf '%s\n' "$$" > "$lock/pid" || { rm -rf "$lock"; return 1; }
}
