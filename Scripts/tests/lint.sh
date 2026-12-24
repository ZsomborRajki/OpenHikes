#!/usr/bin/env bash

source "$(dirname "${BASH_SOURCE[0]}")/support.sh"

lint="$repository_root/Scripts/lint.sh"
# The pin, asked of the script that reads it out of Package.resolved.
export STUB_SWIFTLINT_VERSION="$("$lint" --pinned-version)"
unset STUB_SWIFTLINT_STATUS STUB_SWIFTLINT_OUTPUT || true

run_script "lint with no arguments lints once and reports clean" "$lint"
if expect_status 0 \
    && expect_contains "$calls" "swiftlint lint --strict --quiet --force-exclude" "the recorded calls" \
    && expect_absent "$calls" "--fix" "the recorded calls" \
    && expect_contains "$output" "SwiftLint clean" "the output"; then
    pass
fi

run_script "lint --fix corrects and then re-lints" "$lint" --fix
if expect_status 0 \
    && expect_contains "$calls" "swiftlint lint --fix --quiet --force-exclude" "the recorded calls" \
    && expect_contains "$calls" "swiftlint lint --strict --quiet --force-exclude" "the recorded calls" \
    && expect_contains "$output" "SwiftLint clean" "the output"; then
    pass
fi

run_script "lint --help prints the options without linting" "$lint" --help
if expect_status 0 \
    && expect_contains "$output" "Usage: Scripts/lint.sh" "the help" \
    && expect_absent "$calls" "swiftlint lint" "the recorded calls"; then
    pass
fi

# The four below are the ones a parser that reads only $1 gets wrong.
run_script "lint rejects an unknown option after --help" "$lint" --help --not-a-real-option
if expect_status 64 \
    && expect_contains "$output" "unknown option '--not-a-real-option'" "the error" \
    && expect_absent "$calls" "swiftlint lint" "the recorded calls"; then
    pass
fi

run_script "lint rejects an unknown option after --fix" "$lint" --fix --not-a-real-option
if expect_status 64 \
    && expect_contains "$output" "unknown option '--not-a-real-option'" "the error" \
    && expect_absent "$calls" "swiftlint lint" "the recorded calls"; then
    pass
fi

run_script "lint rejects a trailing operand" "$lint" --fix Sources
if expect_status 64 && expect_contains "$output" "unknown option 'Sources'" "the error"; then
    pass
fi

run_script "lint rejects a single unknown option" "$lint" --strict
if expect_status 64 && expect_contains "$output" "unknown option '--strict'" "the error"; then
    pass
fi

# CI's install step asks for the version this way. The project's own
# Package.resolved is the fixture, and the expected answer is read by a second
# route, a text scan, so the case holds whichever versions the file pins.
swiftlint_resolved="$repository_root/OpenHikes.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
expected_pin="$(awk '/"identity" *: *"swiftlintplugins"/ { found = 1 }
    found && /"version" *:/ { gsub(/[^0-9.]/, ""); print; exit }' "$swiftlint_resolved")"
run_script "lint --pinned-version reads SwiftLintPlugins' pin out of Package.resolved" \
    "$lint" --pinned-version
if expect_status 0 && expect_absent "$calls" "swiftlint" "the recorded calls"; then
    if [[ -n "$expected_pin" && "$output" == "$expected_pin" ]]; then
        pass
    else
        fail "expected SwiftLintPlugins' pin, ${expected_pin:-which Package.resolved does not name}" \
            "$output"
    fi
fi

# Without a SwiftLintPlugins version the lint could not run, which is not a
# clean one. In the first three every other pin is still there.
mkdir -p "$work/resolved"
sed 's/"swiftlintplugins"/"renamed-plugin"/' "$swiftlint_resolved" > "$work/resolved/renamed.json"
jq '(.pins[] | select(.identity == "swiftlintplugins").state) |= {branch: "main", revision}' "$swiftlint_resolved" \
    > "$work/resolved/on-a-branch.json"
jq '(.pins[] | select(.identity == "swiftlintplugins").state.version) = {}' "$swiftlint_resolved" \
    > "$work/resolved/version-object.json"
printf '{"pins": []}' > "$work/resolved/no-pins.json"
sed '$d' "$swiftlint_resolved" > "$work/resolved/cut-short.json"
: > "$work/resolved/empty.json"
for resolved in renamed on-a-branch version-object no-pins cut-short empty missing; do
    OPENHIKES_SWIFTLINT_RESOLVED="$work/resolved/$resolved.json" \
        run_script "lint refuses to run without a SwiftLintPlugins version ($resolved)" "$lint"
    if expect_status 1 \
        && expect_contains "$output" "pins no version of SwiftLintPlugins" "the error" \
        && expect_absent "$calls" "swiftlint lint" "the recorded calls"; then
        pass
    fi
done

run_script "lint --pinned-version takes no --fix" "$lint" --pinned-version --fix
if expect_status 64 && expect_absent "$calls" "swiftlint" "the recorded calls"; then
    pass
fi

# The verdict names the version that ran, never the pin.
pinned_version="$("$lint" --pinned-version)"
export STUB_SWIFTLINT_VERSION="$pinned_version-drifted"

run_script "lint credits a clean verdict to the version that ran" "$lint"
if expect_status 0 \
    && expect_contains "$output" "swiftlint $STUB_SWIFTLINT_VERSION installed" "the warning" \
    && expect_contains "$output" \
        "SwiftLint clean ($STUB_SWIFTLINT_VERSION, --strict; CI pins $pinned_version)." \
        "the output"; then
    pass
fi

export STUB_SWIFTLINT_STATUS=2
run_script "lint credits a violation verdict to the version that ran" "$lint"
if expect_status 2 \
    && expect_contains "$output" \
        "found violations ($STUB_SWIFTLINT_VERSION, --strict; CI pins $pinned_version)." \
        "the error"; then
    pass
fi
unset STUB_SWIFTLINT_STATUS

export STUB_SWIFTLINT_VERSION="$pinned_version"
