#!/usr/bin/env bash

source "$(dirname "${BASH_SOURCE[0]}")/support.sh"

# Scripts/vector-extras.sh builds the extras, and uploads them.
vector_extras="$repository_root/Scripts/vector-extras.sh"
extras_work="$work/vector-extras"
mkdir -p "$extras_work"

# The build cuts the planet twice in its scratch directory — the points and
# lines once, the areas whose names it keeps once and then the named ones among
# those, because osmium cannot ask for a kind and a name at once — and merges
# the two into the one file Planetiler reads. It hands Planetiler the same
# scratch directory and removes it after, and what a work directory passed in
# already holds is not its to remove: a `tmp` of the caller's own, or another
# build's scratch files. The stub writes a file into the scratch directory it
# is given, and the archive it is asked for.
cat > "$stub_bin/planetiler" <<'STUB'
#!/usr/bin/env bash
printf 'planetiler %s\n' "$*" >> "$STUB_CALL_LOG"
for argument in "$@"; do
    case "$argument" in
        --output=*) : > "${argument#--output=}" ;;
        --tmpdir=*) mkdir -p "${argument#--tmpdir=}" && : > "${argument#--tmpdir=}/scratch" ;;
    esac
done
STUB
chmod +x "$stub_bin/planetiler"
extras_build="$extras_work/build"
mkdir -p "$extras_build/tmp"
printf 'keep' > "$extras_build/tmp/keep"
printf 'planet' > "$extras_work/planet.osm.pbf"

STUB_OSMIUM_TIMESTAMP="2026-11-17T21:00:00Z" \
    run_script "vector-extras build cuts the points and the named areas, merges them, and removes only its scratch" \
    "$vector_extras" build "$extras_work/planet.osm.pbf" "$extras_build"
leftover_scratch="$(find "$extras_build" -maxdepth 1 -name 'tmp.*')"
extras_scratch="$(sed -nE 's/.*--tmpdir=([^ ]+).*/\1/p' <<< "$calls")"
extras_steps="osmium fileinfo --get header.option.osmosis_replication_timestamp $extras_work/planet.osm.pbf
osmium tags-filter $extras_work/planet.osm.pbf --expressions=$repository_root/Scripts/lib/vector-extras.filter \
--output=$extras_scratch/points.osm.pbf --overwrite
osmium tags-filter $extras_work/planet.osm.pbf --expressions=$repository_root/Scripts/lib/vector-extras-areas.filter \
--output=$extras_scratch/areas.osm.pbf --overwrite
osmium tags-filter $extras_scratch/areas.osm.pbf wr/name --output=$extras_scratch/named-areas.osm.pbf --overwrite
osmium merge $extras_scratch/points.osm.pbf $extras_scratch/named-areas.osm.pbf \
--output=$extras_build/extras.osm.pbf --overwrite"
if expect_status 0 \
    && expect_contains "$output" "built $extras_build/extras-20261117-21.pmtiles" "the output" \
    && expect_contains "$calls" "--tmpdir=$extras_build/tmp." "the recorded calls" \
    && expect_contains "$calls" "--osm_path=$extras_build/extras.osm.pbf" "the recorded calls"; then
    if [[ "$(grep '^osmium ' <<< "$calls")" != "$extras_steps" ]]; then
        fail "osmium was not handed the two cuts and the merge, in that order" "$calls"
    elif [[ ! -f "$extras_build/tmp/keep" ]]; then
        fail "the work directory's own tmp was removed"
    elif [[ -n "$leftover_scratch" ]]; then
        fail "the build left its scratch directory behind" "$leftover_scratch"
    else
        pass
    fi
fi

stub_bucket

# Scripts/vector-extras.sh uploads the extras in parts too, into a bucket of
# their own here, under a name the tile server's cache keeps for a day. It
# asks whether the name is free, then completes the upload on condition that
# it still is, and only that condition stops a second upload that also found
# the name free from replacing the first: without it, an upload made alone
# goes exactly as it does with it.
extras_bucket="$bucket_work/extras-bucket"
mkdir -p "$extras_bucket"
extras_archive="$extras_work/extras-20261120-00.pmtiles"
printf 'archive' > "$extras_archive"
STUB_BUCKET="$extras_bucket" \
    run_script "vector-extras upload sends the extras in parts, completed on condition that the name is still free" \
    "$vector_extras" upload "$extras_archive"
if expect_status 0 \
    && expect_contains "$calls" "?uploads" "the requests" \
    && expect_contains "$calls" "-X POST -H If-None-Match: * -H Content-Type: application/xml" "the completion" \
    && expect_contains "$output" "uploaded extras-20261120-00.pmtiles (7 bytes) as" "the output" \
    && expect_contains "$output" "next, Scripts/vector-archives.sh use extras-20261120-00" "the output"; then
    if cmp -s "$extras_bucket/extras-20261120-00.pmtiles" "$extras_archive"; then
        pass
    else
        fail "the bucket does not hold the extras"
    fi
fi

STUB_BUCKET="$extras_bucket" \
    run_script "vector-extras upload refuses a name already in the bucket, before sending anything" \
    "$vector_extras" upload "$extras_archive"
if expect_status 1 \
    && expect_contains "$output" "extras-20261120-00.pmtiles is already in stub-bucket; build from a newer planet" \
        "the error" \
    && expect_absent "$calls" "?uploads" "the requests"; then
    pass
fi

extras_archive="$extras_work/extras-20261120-01.pmtiles"
printf 'archive' > "$extras_archive"
STUB_BUCKET="$extras_bucket" STUB_LANDS_FIRST=extras-20261120-01.pmtiles \
    run_script "vector-extras upload refuses a name another upload took after it was found free" \
    "$vector_extras" upload "$extras_archive"
if expect_status 1 \
    && expect_contains "$output" "extras-20261120-01.pmtiles reached stub-bucket from another upload first" "the error" \
    && expect_contains "$calls" \
        "-X DELETE https://stub-account.r2.cloudflarestorage.com/stub-bucket/extras-20261120-01.pmtiles?uploadId=stub%2Bupload" \
        "the requests"; then
    if [[ "$(cat "$extras_bucket/extras-20261120-01.pmtiles")" == another ]]; then
        pass
    else
        fail "the upload was written over the one that landed first"
    fi
fi
