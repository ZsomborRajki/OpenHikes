#!/usr/bin/env bash
#
# Finds hinge, sourced by Scripts/duo-pose.sh and Scripts/lib/screenshots.sh.
# Not executable on its own.
#
# hinge (https://github.com/artemnovichkov/hinge) is the only scriptable way to
# fold an iPhone Duo simulator. It is an optional tool, `brew install
# artemnovichkov/tap/hinge`, and only opening a Duo needs it: a simulator boots
# closed. Its version is not checked, because a hinge too old fails on the first
# option it does not know, and Scripts/duo-pose.sh quotes that failure.

# Prints the hinge to run. When there is none, prints what to do about it
# instead and returns 1. OPENHIKES_HINGE names one in place of the one on PATH:
# Scripts/run-script-tests.sh's seam for a machine without it.
hinge_command() {
    local hinge
    hinge="${OPENHIKES_HINGE:-$(command -v hinge || true)}"
    if [[ -z "$hinge" || ! -x "$hinge" ]]; then
        echo "hinge is not installed (brew install artemnovichkov/tap/hinge)."
        return 1
    fi
    printf '%s\n' "$hinge"
}
