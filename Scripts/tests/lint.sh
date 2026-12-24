#!/usr/bin/env bash

source "$(dirname "${BASH_SOURCE[0]}")/support.sh"

lint="$repository_root/Scripts/lint.sh"
# The pin, asked of the script that reads it out of Package.resolved.
export STUB_SWIFTLINT_VERSION="$("$lint" --pinned-version)"
unset STUB_SWIFTLINT_STATUS STUB_SWIFTLINT_OUTPUT || true

run_script "lint with no arguments lints once and reports clean" "$lint"
check 0 \
    calls+ "swiftlint lint --strict --quiet --force-exclude" \
    calls- "--fix" \
    output+ "SwiftLint clean"

run_script "lint --fix corrects and then re-lints" "$lint" --fix
check 0 \
    calls+ "swiftlint lint --fix --quiet --force-exclude" \
    calls+ "swiftlint lint --strict --quiet --force-exclude" \
    output+ "SwiftLint clean"

run_script "lint --help prints the options without linting" "$lint" --help
check 0 \
    output+ "Usage: Scripts/lint.sh" \
    calls- "swiftlint lint"

# The four below are the ones a parser that reads only $1 gets wrong.
run_script "lint rejects an unknown option after --help" "$lint" --help --not-a-real-option
check 64 \
    output+ "unknown option '--not-a-real-option'" \
    calls- "swiftlint lint"

run_script "lint rejects an unknown option after --fix" "$lint" --fix --not-a-real-option
check 64 \
    output+ "unknown option '--not-a-real-option'" \
    calls- "swiftlint lint"

run_script "lint rejects a trailing operand" "$lint" --fix Sources
check 64 output+ "unknown option 'Sources'"

run_script "lint rejects a single unknown option" "$lint" --strict
check 64 output+ "unknown option '--strict'"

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
    check 1 \
        output+ "pins no version of SwiftLintPlugins" \
        calls- "swiftlint lint"
done

run_script "lint --pinned-version takes no --fix" "$lint" --pinned-version --fix
check 64 calls- "swiftlint"

# The verdict names the version that ran, never the pin.
pinned_version="$("$lint" --pinned-version)"
export STUB_SWIFTLINT_VERSION="$pinned_version-drifted"

run_script "lint credits a clean verdict to the version that ran" "$lint"
check 0 \
    output+ "swiftlint $STUB_SWIFTLINT_VERSION installed" \
    output+ "SwiftLint clean ($STUB_SWIFTLINT_VERSION, --strict; CI pins $pinned_version)."

export STUB_SWIFTLINT_STATUS=2
run_script "lint credits a violation verdict to the version that ran" "$lint"
check 2 output+ "found violations ($STUB_SWIFTLINT_VERSION, --strict; CI pins $pinned_version)."
unset STUB_SWIFTLINT_STATUS

export STUB_SWIFTLINT_VERSION="$pinned_version"
