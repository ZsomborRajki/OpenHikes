#!/usr/bin/env bash
#
# Option parsing and failure, sourced by the scripts under Scripts/ that read
# options or stop with a message. Not executable on its own.
#
# Each script used to carry its own copy, and the copies drifted: one
# `require_value` refused only a missing value, so `sim-pool.sh acquire
# --owner --keep-data` took `--keep-data` for the owner's name.

# Refuses an option whose value is missing, or is the next option instead.
# Prints the caller's `usage` and exits 2, as any other mistake in the
# arguments does. Called as `require_value "$1" "${2:-}"`.
require_value() {
    local option="$1"
    local value="${2:-}"
    if [[ -z "$value" || "$value" == --* ]]; then
        echo "Missing value for $option." >&2
        if declare -F usage >/dev/null; then
            usage >&2
        fi
        exit 2
    fi
}

# Stops the script with exit status 1, its message led by the caller's
# `die_prefix` (its own name, as `offline-countries`), or by `error` when it
# sets none.
die() {
    echo "${die_prefix:-error}: $*" >&2
    exit 1
}
