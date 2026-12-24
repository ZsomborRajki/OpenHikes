#!/usr/bin/env bash

source "$(dirname "${BASH_SOURCE[0]}")/support.sh"

# Scripts/release-version.sh is the TestFlight workflow's one decision: the
# build number App Store Connect will accept, made once per upload, on a runner
# nobody watches.
release_work="$work/release"
mkdir -p "$release_work"

# A repository of its own, so the tags read are the fixture's and never this
# checkout's. The script reads the tags of the repository it is run in.
release_version="$repository_root/Scripts/release-version.sh"
release_repository="$release_work/repository"
git init -q "$release_repository"
git -C "$release_repository" -c user.name=Fixture -c user.email=fixture@example.com \
    -c commit.gpgsign=false -c core.hooksPath=/dev/null commit -q --allow-empty -m "Fixture"
run_release_version() {
    ( cd "$release_repository" && "$release_version" "$@" )
}

# What a checkout that fetched no tags looks like. None of these is of the shape
# the workflow makes, so none says the release tags are here.
for fixture_tag in v1.4-rc1 v1.4-20-rc1 vacation; do
    git -C "$release_repository" tag "$fixture_tag"
done
for chosen in "" 3; do
    run_script "release-version refuses a checkout with no release tag${chosen:+, given a build}" \
        run_release_version --version 1.5 ${chosen:+--build "$chosen"}
    check 1 \
        output+ "no release tag here" \
        output- "tag="
done

# Compared as numbers: as text, 9 sorts above 10, and 030 is 24 to shell
# arithmetic. The tags above name no build, and 1.4.1's builds are not 1.4's.
for fixture_tag in v1.4-9 v1.4-10 v1.4.1-030; do
    git -C "$release_repository" tag "$fixture_tag"
done
run_script "release-version counts on from the version's highest tagged build" \
    run_release_version --version 1.4
check 0 output+ $'build=11\ntag=v1.4-11'

run_script "release-version starts a new version at build 1" \
    run_release_version --version 1.5
check 0 output+ $'version=1.5\nbuild=1\ntag=v1.5-1'

# A build typed for a version that already has a higher one, whose own tag is
# free: App Store Connect would refuse it only after the archive.
run_script "release-version refuses a chosen build below one the version has tagged" \
    run_release_version --version 1.4.1 --build 1
check 1 \
    output+ "1.4.1 already has build 30, tagged v1.4.1-030" \
    output+ "The next free build is 31." \
    output- "tag="

run_script "release-version takes the build it is given" \
    run_release_version --version 1.5.1 --build 40
check 0 output+ $'version=1.5.1\nbuild=40\ntag=v1.5.1-40'

# The way past an upload from Xcode that was never tagged: any build above
# the highest this repository knows for the version, from the next free one.
for chosen in 11 12; do
    run_script "release-version takes the chosen build $chosen, above the version's highest" \
        run_release_version --version 1.4 --build "$chosen"
    check 0 output+ $'version=1.4\nbuild='"$chosen"$'\ntag=v1.4-'"$chosen"
done

# 2^64, which shell arithmetic wraps to 0.
run_script "release-version takes a chosen build too long for shell arithmetic" \
    run_release_version --version 1.4 --build 18446744073709551616
check 0 output+ $'build=18446744073709551616\ntag=v1.4-18446744073709551616'

run_script "release-version refuses a build that was already uploaded" \
    run_release_version --version 1.4 --build 10
check 1 \
    output+ "v1.4-10 already exists" \
    output+ "The next free build is 11." \
    output- "tag="

for malformed in 1.5beta 1.2.3.4 1.05 v1.5; do
    run_script "release-version refuses the version '$malformed'" \
        run_release_version --version "$malformed"
    check 2 output+ "is not a version"
done

run_script "release-version refuses a build that is not a whole number" \
    run_release_version --version 1.5 --build 3a
check 2 output+ "is not a build number"

run_script "release-version needs a value with --build" \
    run_release_version --build --version 1.5
check 2 output+ "Missing value for --build"

run_script "release-version requires a version" \
    run_release_version
check 2 output+ "--version is required"
