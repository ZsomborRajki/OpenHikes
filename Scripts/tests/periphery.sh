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
check 0 \
    calls+ "periphery scan --quiet --disable-update-check" \
    calls- "--exclude-tests" \
    output+ "No unused code detected" \
    calls+ "xcodebuild -project OpenHikes.xcodeproj -scheme OpenHikes -parallelizeTargets -derivedDataPath $periphery_derived_data -quiet build-for-testing" \
    calls+ "COMPILER_INDEX_STORE_ENABLE=YES" \
    calls+ "-skipPackagePluginValidation -destination generic/platform=iOS Simulator" \
    calls+ "--index-store-path $periphery_derived_data/Index.noindex/DataStore"

export STUB_XCODEBUILD_STATUS=65
run_script "periphery does not scan when its build failed" "$periphery" \
    --derived-data "$periphery_derived_data"
check 1 \
    output+ "the build Periphery reads its index from failed" \
    calls- "periphery scan"
unset STUB_XCODEBUILD_STATUS

run_script "periphery --derived-data needs a path" "$periphery" --derived-data
check 2 \
    output+ "Missing value for --derived-data" \
    calls- "xcodebuild"

run_script "periphery --derived-data does not take the next option for its path" \
    "$periphery" --derived-data --exclude-tests
check 2 \
    output+ "Missing value for --derived-data" \
    calls- "xcodebuild"

run_script "periphery --exclude-tests reaches the scan" "$periphery" --exclude-tests \
    --derived-data "$periphery_derived_data"
check 0 calls+ "--exclude-tests"

# A Periphery that did not understand the configuration says so in a line above
# an otherwise ordinary, and clean, result.
export STUB_PERIPHERY_OUTPUT="warning: .periphery.yml: invalid key 'retain_hashable_properties'
* No unused code detected."
run_script "periphery fails a scan that did not read .periphery.yml" "$periphery" \
    --derived-data "$periphery_derived_data"
check 1 output+ "did not read .periphery.yml as written"

export STUB_PERIPHERY_OUTPUT="error: The '--targets' option is required."
export STUB_PERIPHERY_STATUS=1
run_script "periphery reports a missing option as a broken config, not a finding" "$periphery" \
    --derived-data "$periphery_derived_data"
check 1 output+ "did not read .periphery.yml as written"
unset STUB_PERIPHERY_OUTPUT STUB_PERIPHERY_STATUS

export STUB_PERIPHERY_STATUS=1
run_script "periphery reports a scan that could not complete" "$periphery" \
    --derived-data "$periphery_derived_data"
check 1 output+ "nothing was analysed"
unset STUB_PERIPHERY_STATUS

# An error rather than a warning: 2.21.2 reads none of .periphery.yml and still
# prints a clean result. It stays older than the pin however far that moves.
export STUB_PERIPHERY_VERSION="2.21.2"
run_script "periphery refuses a version older than the pin" "$periphery"
check 1 \
    output+ "2.21.2 installed" \
    calls- "periphery scan"

# Far enough above the pin to stay newer than any it moves to.
export STUB_PERIPHERY_VERSION="99.0.0"
run_script "periphery warns about a version newer than the pin and scans on" "$periphery" \
    --derived-data "$periphery_derived_data"
check 0 \
    output+ "99.0.0 installed" \
    calls+ "periphery scan"
export STUB_PERIPHERY_VERSION="$periphery_pin"

run_script "periphery --help prints the options without scanning" "$periphery" --help
check 0 \
    output+ "Usage: Scripts/periphery.sh" \
    output+ ".build/periphery" \
    calls- "periphery scan"

run_script "periphery rejects an unknown option after --exclude-tests" \
    "$periphery" --exclude-tests --not-a-real-option
check 2 \
    output+ "unknown option '--not-a-real-option'" \
    calls- "periphery scan"
