#!/usr/bin/env bash
#
# Building a script's Swift tool, sourced by Scripts/offline-countries.sh and
# Scripts/trail-cells.sh. Not executable on its own. Needs Scripts/lib/args.sh
# for `die`.
#
# `prepare_tool <tool> <swiftc flags…>` compiles the caller's `tool_sources`
# into <tool> when it is missing or older than one of them. The calling script
# and this file count among the sources, because the flags are written there:
# otherwise a change to them would keep running the old tool until some Swift
# source was touched.

prepare_tool() {
    local tool="$1"
    shift
    local caller="${BASH_SOURCE[${#BASH_SOURCE[@]}-1]}"
    local sources=() source stale=false
    while IFS= read -r source; do
        sources+=("$source")
    done < <(tool_sources)
    for source in "${sources[@]}" "$caller" "${BASH_SOURCE[0]}"; do
        [[ -f "$source" ]] || die "missing $source"
        if [[ ! -x "$tool" || "$source" -nt "$tool" ]]; then
            stale=true
        fi
    done
    [[ "$stale" == true ]] || return 0
    mkdir -p "$(dirname "$tool")"
    swiftc "$@" -o "$tool" "${sources[@]}" \
        || die "the tool did not compile ($(basename "$tool"))."
}
