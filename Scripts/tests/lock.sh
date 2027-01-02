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

# Two waiters that read the same dead holder: the first asks whether it is
# alive, and by the time it has its answer the second has taken the lock over.
# `kill` is a function that runs the second in between, once.
taken_lock="$work/taken.lock"
mkdir "$taken_lock"
true & dead_pid=$!
wait "$dead_pid"
printf '%s\n' "$dead_pid" > "$taken_lock/pid"
export LOCK_LIBRARY="$repository_root/Scripts/lib/lock.sh" TAKEN_LOCK="$taken_lock" SECOND_WAITER="$work/second-waiter"
cat > "$SECOND_WAITER" <<'STUB'
#!/usr/bin/env bash
source "$LOCK_LIBRARY"
take_lock "$TAKEN_LOCK" && echo "$$" > "$SECOND_WAITER.pid"
STUB
chmod +x "$SECOND_WAITER"
run_script "take_lock leaves a lock another waiter took over while it asked after the dead holder" bash -c '
    source "$LOCK_LIBRARY"
    kill() {
        unset -f kill
        "$SECOND_WAITER"
        return 1
    }
    take_lock "$TAKEN_LOCK" || { echo "held by [$lock_holder]"; exit 1; }'
if expect_status 1 && expect_contains "$output" "held by [$(cat "$SECOND_WAITER.pid")]" "the output"; then
    if [[ "$(cat "$taken_lock/pid")" == "$(cat "$SECOND_WAITER.pid")" ]]; then
        pass
    else
        fail "the second waiter's lock was taken from it"
    fi
fi

# An earlier copy of lock.sh takes over without waiting for `lockf`. `rm` is a
# stub that has one do so between the reading of the dead PID and its removal.
rm -rf "$taken_lock"
mkdir "$taken_lock"
printf '%s\n' "$dead_pid" > "$taken_lock/pid"
export LIVE_PID="$$"
mkdir "$work/racing-bin"
cat > "$work/racing-bin/rm" <<'STUB'
#!/usr/bin/env bash
/bin/rm -rf "$TAKEN_LOCK"
mkdir "$TAKEN_LOCK"
echo "$LIVE_PID" > "$TAKEN_LOCK/pid"
exec /bin/rm "$@"
STUB
chmod +x "$work/racing-bin/rm"
run_script "take_lock leaves a lock an earlier copy of it took over while it removed the dead holder's" bash -c '
    source "$LOCK_LIBRARY"
    PATH="$1:$PATH"
    take_lock "$TAKEN_LOCK" || { echo "held by [$lock_holder]"; exit 1; }' _ "$work/racing-bin"
check 1 output+ "held by [$$]"

# The pool's folder can be given as a relative path.
printf '%s\n' "$dead_pid" > "$taken_lock/pid"
run_script "take_lock takes over an abandoned lock named by a relative path" bash -c '
    source "$LOCK_LIBRARY"
    cd "$1" && take_lock taken.lock && [[ "$(cat taken.lock/pid)" == "$$" ]]' _ "$work"
check 0
