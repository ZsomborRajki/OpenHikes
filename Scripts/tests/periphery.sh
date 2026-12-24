#!/usr/bin/env bash

source "$(dirname "${BASH_SOURCE[0]}")/support.sh"

periphery="$repository_root/Scripts/periphery.sh"
# The pin, read out of the script that holds it.
periphery_pin="$(sed -n 's/^pinned="\(.*\)"$/\1/p' "$periphery")"
export STUB_PERIPHERY_VERSION="$periphery_pin"
unset STUB_PERIPHERY_STATUS STUB_PERIPHERY_OUTPUT STUB_XCODEBUILD_STATUS || true
# Every case that reaches the build names a folder under the suite's own
# scratch directory, because the script writes its build log into the folder
# and the default one is inside the working tree.
periphery_derived_data="$work/periphery-derived-data"

# Periphery's own build shares one index between every checkout on the machine,
# so the script builds into the folder it was given, scans exactly that folder's
# index, and Periphery builds nothing.
run_script "periphery scans the index it built, in the folder it was given" \
    "$periphery" --derived-data "$periphery_derived_data"
if expect_status 0 \
    && expect_contains "$calls" "periphery scan --quiet --disable-update-check" \
        "the recorded calls" \
    && expect_absent "$calls" "--exclude-tests" "the recorded calls" \
    && expect_contains "$output" "No unused code detected" "the output" \
    && expect_contains "$calls" \
        "xcodebuild -project OpenHikes.xcodeproj -scheme OpenHikes -parallelizeTargets -derivedDataPath $periphery_derived_data -quiet build-for-testing" \
        "the recorded calls" \
    && expect_contains "$calls" "COMPILER_INDEX_STORE_ENABLE=YES" "the recorded calls" \
    && expect_contains "$calls" "-skipPackagePluginValidation -destination generic/platform=iOS Simulator" \
        "the recorded calls" \
    && expect_contains "$calls" \
        "--index-store-path $periphery_derived_data/Index.noindex/DataStore" \
        "the recorded calls"; then
    pass
fi

export STUB_XCODEBUILD_STATUS=65
run_script "periphery does not scan when its build failed" "$periphery" \
    --derived-data "$periphery_derived_data"
if expect_status 1 \
    && expect_contains "$output" "the build Periphery reads its index from failed" "the error" \
    && expect_absent "$calls" "periphery scan" "the recorded calls"; then
    pass
fi
unset STUB_XCODEBUILD_STATUS

run_script "periphery --derived-data needs a path" "$periphery" --derived-data
if expect_status 2 \
    && expect_contains "$output" "Missing value for --derived-data" "the error" \
    && expect_absent "$calls" "xcodebuild" "the recorded calls"; then
    pass
fi

run_script "periphery --derived-data does not take the next option for its path" \
    "$periphery" --derived-data --exclude-tests
if expect_status 2 \
    && expect_contains "$output" "Missing value for --derived-data" "the error" \
    && expect_absent "$calls" "xcodebuild" "the recorded calls"; then
    pass
fi

run_script "periphery --exclude-tests reaches the scan" "$periphery" --exclude-tests \
    --derived-data "$periphery_derived_data"
if expect_status 0 \
    && expect_contains "$calls" "--exclude-tests" "the recorded calls"; then
    pass
fi

# A Periphery that did not understand the configuration says so in a line above
# an otherwise ordinary, and clean, result.
export STUB_PERIPHERY_OUTPUT="warning: .periphery.yml: invalid key 'retain_hashable_properties'
* No unused code detected."
run_script "periphery fails a scan that did not read .periphery.yml" "$periphery" \
    --derived-data "$periphery_derived_data"
if expect_status 1 \
    && expect_contains "$output" "did not read .periphery.yml as written" "the error"; then
    pass
fi

export STUB_PERIPHERY_OUTPUT="error: The '--targets' option is required."
export STUB_PERIPHERY_STATUS=1
run_script "periphery reports a missing option as a broken config, not a finding" "$periphery" \
    --derived-data "$periphery_derived_data"
if expect_status 1 \
    && expect_contains "$output" "did not read .periphery.yml as written" "the error"; then
    pass
fi
unset STUB_PERIPHERY_OUTPUT STUB_PERIPHERY_STATUS

export STUB_PERIPHERY_STATUS=1
run_script "periphery reports a scan that could not complete" "$periphery" \
    --derived-data "$periphery_derived_data"
if expect_status 1 \
    && expect_contains "$output" "nothing was analysed" "the error"; then
    pass
fi
unset STUB_PERIPHERY_STATUS

# An error rather than a warning: 2.21.2 reads none of .periphery.yml and still
# prints a clean result. It stays older than the pin however far that moves.
export STUB_PERIPHERY_VERSION="2.21.2"
run_script "periphery refuses a version older than the pin" "$periphery"
if expect_status 1 \
    && expect_contains "$output" "2.21.2 installed" "the error" \
    && expect_absent "$calls" "periphery scan" "the recorded calls"; then
    pass
fi

# Far enough above the pin to stay newer than any it moves to.
export STUB_PERIPHERY_VERSION="99.0.0"
run_script "periphery warns about a version newer than the pin and scans on" "$periphery" \
    --derived-data "$periphery_derived_data"
if expect_status 0 \
    && expect_contains "$output" "99.0.0 installed" "the warning" \
    && expect_contains "$calls" "periphery scan" "the recorded calls"; then
    pass
fi
export STUB_PERIPHERY_VERSION="$periphery_pin"

run_script "periphery --help prints the options without scanning" "$periphery" --help
if expect_status 0 \
    && expect_contains "$output" "Usage: Scripts/periphery.sh" "the help" \
    && expect_contains "$output" ".build/periphery" "the help" \
    && expect_absent "$calls" "periphery scan" "the recorded calls"; then
    pass
fi

run_script "periphery rejects an unknown option after --exclude-tests" \
    "$periphery" --exclude-tests --not-a-real-option
if expect_status 2 \
    && expect_contains "$output" "unknown option '--not-a-real-option'" "the error" \
    && expect_absent "$calls" "periphery scan" "the recorded calls"; then
    pass
fi
