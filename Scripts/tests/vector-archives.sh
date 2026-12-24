#!/usr/bin/env bash

source "$(dirname "${BASH_SOURCE[0]}")/support.sh"

# Scripts/vector-archives.sh puts the manifest the app reads on the tile
# server, once every archive it names answers, and never one older than the
# server's. `curl` is a stub, at first for the tile server and R2 alone:
# an archive's TileJSON answers 200 unless STUB_MISSING_ARCHIVES names it
# (410), the server's manifest is the file at STUB_SERVED_MANIFEST (a 404
# while there is none), and an upload with -T writes that file and answers
# 200, as `-w "%{http_code}"` prints them.
cat > "$stub_bin/curl" <<'STUB'
#!/usr/bin/env bash
printf 'curl %s\n' "$*" >> "$STUB_CALL_LOG"
out=/dev/null upload="" url=""
while (( $# )); do
    case "$1" in
        -o) out="$2"; shift 2 ;;
        -w|-H|--user|--aws-sigv4) shift 2 ;;
        -T) upload="$2"; shift 2 ;;
        -*) shift ;;
        *) url="$1"; shift ;;
    esac
done
if [[ -n "$upload" ]]; then
    cp "$upload" "$STUB_SERVED_MANIFEST"
    printf '200'
elif [[ "$url" == */manifest.json ]]; then
    if [[ -f "$STUB_SERVED_MANIFEST" ]]; then cp "$STUB_SERVED_MANIFEST" "$out"; printf '200'; else printf '404'; fi
elif [[ "$url" == *.json ]]; then
    name="$(basename "$url" .json)"
    if [[ " ${STUB_MISSING_ARCHIVES:-} " == *" $name "* ]]; then printf '410'; else printf '200'; fi
else
    echo "stub curl: no answer for '$url'" >&2
    exit 64
fi
STUB
chmod +x "$stub_bin/curl"
vector_archives="$repository_root/Scripts/vector-archives.sh"
archives_work="$work/vector-archives"
mkdir -p "$archives_work"
cp "$r2_keys" "$archives_work/r2.env"
cat > "$archives_work/manifest.json" <<'EOF'
{"version": 1, "revision": 2,
 "basemaps": [{"name": "planet-20261117", "schema": 4, "maximumZoom": 15}],
 "extras": [{"name": "extras-20261119", "generation": 2, "minimumZoom": 4}]}
EOF
export OPENHIKES_VECTOR_ARCHIVE_MANIFEST="$archives_work/manifest.json"
export OPENHIKES_TILE_SERVER="https://tiles.example.invalid"
export STUB_SERVED_MANIFEST="$archives_work/served.json"

OPENHIKES_R2_ENV="$archives_work/r2.env" STUB_MISSING_ARCHIVES="extras-20261119" \
    run_script "vector-archives publish refuses a manifest naming an archive the server does not have" \
    "$vector_archives" publish
if expect_status 1 \
    && expect_contains "$output" "answered 410 for extras-20261119" "the error" \
    && expect_absent "$calls" " -T " "the requests"; then
    pass
fi

OPENHIKES_R2_ENV="$archives_work/r2.env" \
    run_script "vector-archives publish puts the manifest in the bucket and reads it back through the server" \
    "$vector_archives" publish
if expect_status 0 \
    && expect_contains "$calls" "-H Content-Type: application/json -T $archives_work/manifest.json" "the upload" \
    && expect_contains "$calls" "stub-account.r2.cloudflarestorage.com/stub-bucket/manifest.json" "the upload" \
    && expect_contains "$output" "published revision 2 to https://tiles.example.invalid" "the output"; then
    pass
fi

OPENHIKES_R2_ENV="$archives_work/r2.env" \
    run_script "vector-archives publish leaves alone a manifest the server already has" \
    "$vector_archives" publish
if expect_status 0 \
    && expect_contains "$output" "already has revision 2" "the output" \
    && expect_absent "$calls" " -T " "the requests"; then
    pass
fi

# An app never moves to a lower revision than it has read, so a manifest that
# is not above the server's would reach none of them.
sed 's/"extras-20261119"/"extras-20261120"/' "$archives_work/manifest.json" > "$archives_work/next.json"
OPENHIKES_R2_ENV="$archives_work/r2.env" OPENHIKES_VECTOR_ARCHIVE_MANIFEST="$archives_work/next.json" \
    run_script "vector-archives publish refuses a revision no higher than the server's" \
    "$vector_archives" publish
if expect_status 1 \
    && expect_contains "$output" "revision 2 is not above 2" "the error" \
    && expect_absent "$calls" " -T " "the requests"; then
    pass
fi

sed 's/"planet-20261117"/"Planet-20261117"/' "$archives_work/manifest.json" > "$archives_work/unsafe.json"
OPENHIKES_VECTOR_ARCHIVE_MANIFEST="$archives_work/unsafe.json" \
    run_script "vector-archives check refuses a name the app would not read" \
    "$vector_archives" check
if expect_status 1 \
    && expect_contains "$output" "'Planet-20261117' is not a name the app reads" "the error"; then
    pass
fi
unset OPENHIKES_VECTOR_ARCHIVE_MANIFEST OPENHIKES_TILE_SERVER STUB_SERVED_MANIFEST

# It also copies Protomaps' build into the bucket, `use` names an archive in the
# manifest, and `prune` deletes what no manifest names.
stub_bucket

cat > "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST" <<'EOF'
{
  "version": 1,
  "revision": 3,
  "basemaps": [
    { "name": "planet-20261117", "schema": 4, "maximumZoom": 15 },
    { "name": "planet-20261001", "schema": 3, "maximumZoom": 14 }
  ],
  "extras": [
    { "name": "extras-20261119", "generation": 2, "minimumZoom": 4 }
  ]
}
EOF
# Protomaps' index lists a build of a schema the app does not read after the
# one it does, and each build's ETag is what S3 gives a file sent in one part.
printf 'archive' > "$STUB_PROTOMAPS/20261118.pmtiles"
printf 'archive' > "$STUB_PROTOMAPS/20261117.pmtiles"
printf 'newer!!!!' > "$STUB_PROTOMAPS/20261119.pmtiles"
basemap_etag="$(md5 -q "$STUB_PROTOMAPS/20261118.pmtiles" | xxd -r -p | md5 -q)-1"
printf '%s' "$basemap_etag" > "$STUB_PROTOMAPS/20261118.pmtiles.etag"
printf '%s' "00000000000000000000000000000000-1" > "$STUB_PROTOMAPS/20261117.pmtiles.etag"
printf '%s' "$basemap_etag" > "$STUB_PROTOMAPS/20261119.pmtiles.etag"
# Two parts of 3 MiB and a byte could have been cut at 2 MiB or at 3.
head -c $(( 3 * 1024 * 1024 + 1 )) /dev/zero > "$STUB_PROTOMAPS/20261116.pmtiles"
printf '%s' "00000000000000000000000000000000-2" > "$STUB_PROTOMAPS/20261116.pmtiles.etag"
printf 'archive' > "$STUB_PROTOMAPS/20261115.pmtiles"
printf '%s' "$(md5 -q "$STUB_PROTOMAPS/20261115.pmtiles" | xxd -r -p | md5 -q)-1" \
    > "$STUB_PROTOMAPS/20261115.pmtiles.etag"
cat > "$STUB_PROTOMAPS/builds.json" <<EOF
[{"key": "20261114.pmtiles", "size": 7, "version": 4}, {"size": 7}, 7,
 {"key": "20261115.pmtiles", "size": 7, "version": "4.15.2"},
 {"key": "20261116.pmtiles", "size": $(( 3 * 1024 * 1024 + 1 )), "version": "4.15.2"},
 {"key": "20261117.pmtiles", "size": 7, "version": "4.15.2"},
 {"key": "20261118.pmtiles", "size": 7, "version": "4.15.2"},
 {"key": "20261119.pmtiles", "size": 9, "version": "5.0.0"}]
EOF

# One attempt is all the download is given, and the build arrives whole on
# it: a file is taken as whole after the transfer that finished it, the last
# one included.
OPENHIKES_DOWNLOAD_ATTEMPTS=1 \
    run_script "vector-archives basemap copies Protomaps' newest build of the app's schema in under Protomaps' own ETag" \
    "$vector_archives" basemap
if expect_status 0 \
    && expect_contains "$output" "Protomaps' 20261118 build, basemaps 4.15.2, 7 bytes" "the output" \
    && expect_contains "$output" "uploaded planet-20261118.pmtiles (7 bytes) as $basemap_etag" "the output" \
    && expect_contains "$calls" "?uploads" "the requests"; then
    if ! cmp -s "$STUB_BUCKET/planet-20261118.pmtiles" "$STUB_PROTOMAPS/20261118.pmtiles"; then
        fail "the bucket does not hold Protomaps' bytes"
    elif ! cmp -s "$OPENHIKES_VECTOR_ARCHIVES_CACHE/planet-20261118.pmtiles" "$STUB_PROTOMAPS/20261118.pmtiles"; then
        fail "no whole local copy was kept for the countries"
    else
        pass
    fi
fi

rm -rf "$OPENHIKES_VECTOR_ARCHIVES_CACHE"
run_script "vector-archives basemap leaves alone a build the bucket holds under Protomaps' ETag, and downloads nothing" \
    "$vector_archives" basemap
if expect_status 0 \
    && expect_contains "$output" "already has planet-20261118 as $basemap_etag" "the output" \
    && expect_absent "$calls" "-C -" "the requests" \
    && expect_absent "$calls" "?uploads" "the requests"; then
    pass
fi

# A copy that does not come to the source's ETag is abandoned before it is
# completed, so the bucket never holds it under the name the manifest would
# give it.
# Parts sent side by side share the cap: eight parts at 16 MiB a second
# are 2 MiB a second each. A part is given up only once it stalls, never at a
# deadline, which a part held to its share of a low cap would never meet.
OPENHIKES_R2_MIB_PER_SECOND=16 \
    run_script "vector-archives basemap abandons a copy that does not come to Protomaps' ETag" \
    "$vector_archives" basemap 20261117
if expect_status 1 \
    && expect_contains "$calls" "--limit-rate 2097152 -o /dev/null -D - --speed-limit 1024 --speed-time 60 -T" \
        "a part's upload" \
    && expect_absent "$calls" "--max-time" "a part's upload" \
    && expect_contains "$output" "not 00000000000000000000000000000000-1; nothing was written" "the error" \
    && expect_contains "$calls" "-X DELETE https://stub-account.r2.cloudflarestorage.com/stub-bucket/planet-20261117.pmtiles?uploadId=stub%2Bupload" \
        "the requests"; then
    if [[ -f "$STUB_BUCKET/planet-20261117.pmtiles" ]]; then
        fail "the bucket holds the copy"
    else
        pass
    fi
fi

run_script "vector-archives basemap refuses a build whose parts could have been cut at more than one size" \
    "$vector_archives" basemap 20261116
if expect_status 1 \
    && expect_contains "$output" "parts could each be 2 to 3 MiB" "the error" \
    && expect_absent "$calls" "-C -" "the requests" \
    && expect_absent "$calls" "?uploads" "the requests"; then
    pass
fi

# The bucket already holds that day's name with other bytes, which would
# refuse the copy only once it was downloaded.
printf 'others' > "$STUB_BUCKET/planet-20261115.pmtiles"
run_script "vector-archives basemap refuses a name the bucket holds other bytes under, before downloading" \
    "$vector_archives" basemap 20261115
if expect_status 1 \
    && expect_contains "$output" "already has planet-20261115 as $(md5 -q "$STUB_BUCKET/planet-20261115.pmtiles")" \
        "the error" \
    && expect_absent "$calls" "-C -" "the requests" \
    && expect_absent "$calls" "?uploads" "the requests"; then
    pass
fi
rm "$STUB_BUCKET/planet-20261115.pmtiles"

cp "$STUB_PROTOMAPS/builds.json" "$bucket_work/builds.json"
for builds in '{"error": "unavailable"}' '[{"key": "20261118.pm' "" \
    '{"latest": {"key": "20261118.pmtiles", "size": 7, "version": "4.15.2"}}'; do
    printf '%s' "$builds" > "$STUB_PROTOMAPS/builds.json"
    run_script "vector-archives basemap refuses an index that lists no builds ($builds)" "$vector_archives" basemap
    if expect_status 1 \
        && expect_contains "$output" "$OPENHIKES_PROTOMAPS_INDEX is not a list of builds" "the error" \
        && expect_absent "$calls" "curl -sI" "the requests"; then
        pass
    fi
done
cp "$bucket_work/builds.json" "$STUB_PROTOMAPS/builds.json"

run_script "vector-archives basemap refuses a day Protomaps built in a schema the app does not read" \
    "$vector_archives" basemap 20261119
if expect_status 1 \
    && expect_contains "$output" "Protomaps built 20261119 with basemaps 5.0.0, and the app reads schema 4" "the error"; then
    pass
fi

# `use` puts the new basemap first, drops the one of its schema behind it,
# which no build would draw from any more, and keeps the first of another
# schema for the builds that read only that. The server has this manifest's
# revision, so the new one is one above it.
cp "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST" "$STUB_SERVED_MANIFEST"
run_script "vector-archives use heads the basemaps with an archive and keeps only another schema's behind it" \
    "$vector_archives" use planet-20261118
if expect_status 0 \
    && expect_contains "$output" "planet-20261118 heads the basemaps at revision 4" "the output"; then
    expected_basemaps="$(printf '%s\n' \
        '    { "name": "planet-20261118", "schema": 4, "maximumZoom": 15 },' \
        '    { "name": "planet-20261001", "schema": 3, "maximumZoom": 14 }')"
    manifest_now="$(cat "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST")"
    if expect_contains "$manifest_now" "\"revision\": 4," "the manifest" \
        && expect_contains "$manifest_now" "$expected_basemaps" "the manifest" \
        && expect_contains "$manifest_now" '"name": "extras-20261119", "generation": 2, "minimumZoom": 4' "the manifest" \
        && expect_absent "$manifest_now" "planet-20261117" "the manifest"; then
        pass
    fi
fi

# A second archive named before the manifest is published goes out in the
# same revision: apps only ever see the published ones.
run_script "vector-archives use raises the revision once for every archive named before a publish" \
    "$vector_archives" use extras-20261120
if expect_status 0 \
    && expect_contains "$output" "extras-20261120 heads the extras at revision 4" "the output" \
    && expect_absent "$(cat "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST")" "extras-20261119" "the manifest"; then
    pass
fi

# Naming an archive the list already has, as a step back would, keeps its
# own schema and zoom: given the head's, it would be drawn by builds of a
# schema it is not, in place of the one they read.
run_script "vector-archives use keeps the schema of an archive the list already has" \
    "$vector_archives" use planet-20261001
if expect_status 0 \
    && expect_contains "$output" "planet-20261001 heads the basemaps at revision 4" "the output"; then
    expected_basemaps="$(printf '%s\n' \
        '    { "name": "planet-20261001", "schema": 3, "maximumZoom": 14 },' \
        '    { "name": "planet-20261118", "schema": 4, "maximumZoom": 15 }')"
    if expect_contains "$(cat "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST")" "$expected_basemaps" "the manifest"; then
        pass
    fi
fi

# An archive already first still drops one of its generation behind it,
# which every build passes over for it: the manifest of an extras build kept
# listed while the countries were cut from it.
cat > "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST" <<'EOF'
{
  "version": 1,
  "revision": 4,
  "basemaps": [
    { "name": "planet-20261118", "schema": 4, "maximumZoom": 15 },
    { "name": "planet-20261001", "schema": 3, "maximumZoom": 14 }
  ],
  "extras": [
    { "name": "extras-20261120", "generation": 2, "minimumZoom": 4 },
    { "name": "extras-20261119", "generation": 2, "minimumZoom": 4 }
  ]
}
EOF
run_script "vector-archives use drops what no build draws behind an archive already first" \
    "$vector_archives" use extras-20261120
if expect_status 0 \
    && expect_contains "$output" "extras-20261120 heads the extras at revision 4" "the output" \
    && expect_absent "$(cat "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST")" "extras-20261119" "the manifest"; then
    pass
fi

run_script "vector-archives use leaves a manifest alone where the archive is first and nothing is behind it" \
    "$vector_archives" use extras-20261120
if expect_status 0 \
    && expect_contains "$output" "extras-20261120 is already the manifest's first of its extras" "the output"; then
    pass
fi

STUB_MISSING_ARCHIVES="extras-20261121" \
    run_script "vector-archives use refuses an archive the tile server does not serve" \
    "$vector_archives" use extras-20261121
if expect_status 1 \
    && expect_contains "$output" "does not serve extras-20261121; upload it first" "the error" \
    && expect_absent "$(cat "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST")" "extras-20261121" "the manifest"; then
    pass
fi

# Another checkout has since published newer extras as revision 5. Naming a
# basemap here would keep this checkout's extras and publish them over the
# server's, so `use` refuses until the checkout has the server's manifest.
sed -e 's/"revision": 4/"revision": 5/' -e 's/"extras-20261120"/"extras-20261121"/' \
    "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST" > "$STUB_SERVED_MANIFEST"
cp "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST" "$bucket_work/before.json"
run_script "vector-archives use refuses a manifest behind the server's" \
    "$vector_archives" use planet-20261119
if expect_status 1 \
    && expect_contains "$output" "has revision 5, and $OPENHIKES_VECTOR_ARCHIVE_MANIFEST is revision 4" "the error"; then
    if cmp -s "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST" "$bucket_work/before.json"; then
        pass
    else
        fail "the manifest was edited" "$(cat "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST")"
    fi
fi
cp "$bucket_work/before.json" "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST"

# The trail maker's archive has a list of its own, `routing`, which a manifest
# from before it does not have. The first archive names its generation, takes
# the zoom the server reads out of it, and leaves the basemaps and the extras
# as they were; a later one of the same generation takes its place.
cp "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST" "$STUB_SERVED_MANIFEST"
run_script "vector-archives use refuses a first routing archive that names no generation" \
    "$vector_archives" use routing-20261122-00
if expect_status 1 \
    && expect_contains "$output" "has no routing to take the generation from" "the error"; then
    if cmp -s "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST" "$bucket_work/before.json"; then
        pass
    else
        fail "the manifest was edited" "$(cat "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST")"
    fi
fi

run_script "vector-archives use starts the routing list at the generation it is given and the zoom the server reads" \
    "$vector_archives" use routing-20261122-00 --generation 1
if expect_status 0 \
    && expect_contains "$output" "routing-20261122-00 heads the routing at revision 5" "the output"; then
    manifest_now="$(cat "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST")"
    expected_routing="$(printf '%s\n' '  "routing": [' \
        '    { "name": "routing-20261122-00", "generation": 1, "zoom": 12 }' '  ]')"
    if expect_contains "$manifest_now" "$expected_routing" "the manifest" \
        && expect_contains "$manifest_now" '"name": "planet-20261118", "schema": 4, "maximumZoom": 15' "the manifest" \
        && expect_contains "$manifest_now" '"name": "extras-20261120", "generation": 2, "minimumZoom": 4' "the manifest"; then
        pass
    fi
fi

run_script "vector-archives use keeps the routing list when it heads the basemaps" \
    "$vector_archives" use planet-20261001
if expect_status 0 \
    && expect_contains "$(cat "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST")" \
        '{ "name": "routing-20261122-00", "generation": 1, "zoom": 12 }' "the manifest"; then
    pass
fi

run_script "vector-archives use puts a later routing archive in the place of one of its generation" \
    "$vector_archives" use routing-20261129-00
if expect_status 0 \
    && expect_contains "$output" "routing-20261129-00 heads the routing at revision 5" "the output" \
    && expect_contains "$(cat "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST")" \
        '{ "name": "routing-20261129-00", "generation": 1, "zoom": 12 }' "the manifest" \
    && expect_absent "$(cat "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST")" "routing-20261122-00" "the manifest"; then
    pass
fi

# The day hikes', the hiking-routes layer's and the places' archives have a
# list each after `routing`, which a manifest from before them does not have,
# on the routing list's terms: the first names its generation, and each is
# listed at the deepest zoom the server says its tiles are at. The lists go
# in one order whichever is named first.
cp "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST" "$bucket_work/before-squares.json"
run_script "vector-archives use refuses a first trails archive that names no generation" \
    "$vector_archives" use trails-20261122-00
if expect_status 1 && expect_contains "$output" "has no trails to take the generation from" "the error"; then
    if cmp -s "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST" "$bucket_work/before-squares.json"; then
        pass
    else
        fail "the manifest was edited" "$(cat "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST")"
    fi
fi

STUB_TILESET_ZOOM=11 \
    run_script "vector-archives use starts the trails list after the routing list, at the zoom the server reads" \
    "$vector_archives" use trails-20261122-00 --generation 1
if expect_status 0 && expect_contains "$output" "trails-20261122-00 heads the trails at revision 5" "the output"; then
    expected_squares="$(printf '%s\n' '  "routing": [' \
        '    { "name": "routing-20261129-00", "generation": 1, "zoom": 12 }' '  ],' '  "trails": [' \
        '    { "name": "trails-20261122-00", "generation": 1, "zoom": 11 }' '  ]' '}')"
    if expect_contains "$(cat "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST")" "$expected_squares" "the manifest"; then
        pass
    fi
fi

STUB_TILESET_ZOOM=9 run_script "vector-archives use starts the places list after the trails list" \
    "$vector_archives" use places-20261122-00 --generation 1
STUB_TILESET_ZOOM=11 run_script "vector-archives use puts the routes list between the trails and the places" \
    "$vector_archives" use routes-20261122-00 --generation 1
if expect_status 0 && expect_contains "$output" "routes-20261122-00 heads the routes at revision 5" "the output"; then
    expected_squares="$(printf '%s\n' '  "trails": [' \
        '    { "name": "trails-20261122-00", "generation": 1, "zoom": 11 }' '  ],' '  "routes": [' \
        '    { "name": "routes-20261122-00", "generation": 1, "zoom": 11 }' '  ],' '  "places": [' \
        '    { "name": "places-20261122-00", "generation": 1, "zoom": 9 }' '  ]' '}')"
    if expect_contains "$(cat "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST")" "$expected_squares" "the manifest"; then
        pass
    fi
fi

STUB_TILESET_ZOOM=11 run_script "vector-archives use puts a later trails archive in the place of one of its generation" \
    "$vector_archives" use trails-20261129-00
if expect_status 0 \
    && expect_contains "$(cat "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST")" \
        '{ "name": "trails-20261129-00", "generation": 1, "zoom": 11 }' "the manifest" \
    && expect_absent "$(cat "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST")" "trails-20261122-00" "the manifest" \
    && expect_contains "$(cat "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST")" "routes-20261122-00" "the manifest"; then
    pass
fi

# A manifest with none of the lists of squares is written as it was before
# there were any, byte for byte.
cat > "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST" <<'EOF'
{
  "version": 1,
  "revision": 6,
  "basemaps": [
    { "name": "planet-20261118", "schema": 4, "maximumZoom": 15 }
  ],
  "extras": [
    { "name": "extras-20261120", "generation": 2, "minimumZoom": 4 }
  ]
}
EOF
cp "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST" "$STUB_SERVED_MANIFEST"
run_script "vector-archives use writes a manifest with no lists of squares as it was before there were any" \
    "$vector_archives" use extras-20261121
expected_manifest="$(printf '%s\n' '{' '  "version": 1,' '  "revision": 7,' '  "basemaps": [' \
    '    { "name": "planet-20261118", "schema": 4, "maximumZoom": 15 }' '  ],' '  "extras": [' \
    '    { "name": "extras-20261121", "generation": 2, "minimumZoom": 4 }' '  ]' '}')"
if expect_status 0; then
    if [[ "$(cat "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST")" == "$expected_manifest" ]]; then
        pass
    else
        fail "the manifest is not the one written before there were lists of squares" \
            "$(cat "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST")"
    fi
fi

# `publish` holds the file to the server's copy byte for byte, so the manifest
# the app bundles comes back as it is laid out when `use` puts the head of any
# of its lists back.
bundled_manifest="$repository_root/OpenHikes/Tiles/Vector/VectorTileArchiveManifest.json"
bundled_revision="$(jq .revision "$bundled_manifest")"
for list in $(jq -r 'to_entries[] | select(.value | type == "array").key' "$bundled_manifest"); do
    head_archive="$(jq -r --arg list "$list" '.[$list][0].name' "$bundled_manifest")"
    sed -e "s/\"revision\": $bundled_revision,/\"revision\": $(( bundled_revision - 1 )),/" \
        -e "s/\"$head_archive\"/\"${head_archive%%-*}-20200101\"/" "$bundled_manifest" > "$STUB_SERVED_MANIFEST"
    cp "$STUB_SERVED_MANIFEST" "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST"
    STUB_TILESET_ZOOM="$(jq --arg list "$list" '.[$list][0].zoom // 0' "$bundled_manifest")" \
        run_script "vector-archives use writes the bundled manifest as it stands, with the head of its $list put back" \
        "$vector_archives" use "$head_archive"
    if expect_status 0; then
        if cmp -s "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST" "$bundled_manifest"; then pass
        else fail "the manifest differs from the bundled one" "$(cat "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST")"; fi
    fi
done

# A manifest with a hole in it, in whichever list, is refused rather than
# written again around it: no app would read what came out.
for hole in basemaps.schema extras.generation trails.zoom; do
    jq --arg list "${hole%.*}" --arg field "${hole#*.}" 'del(.[$list][0][$field])' "$bundled_manifest" \
        > "$STUB_SERVED_MANIFEST"
    cp "$STUB_SERVED_MANIFEST" "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST"
    run_script "vector-archives use refuses a manifest whose ${hole%.*} have no ${hole#*.}" \
        "$vector_archives" use planet-20270101 --schema 4
    if expect_status 1 \
        && expect_contains "$output" "${hole%.*} 0 in $OPENHIKES_VECTOR_ARCHIVE_MANIFEST has no ${hole#*.}" "the error"; then
        if cmp -s "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST" "$STUB_SERVED_MANIFEST"; then pass
        else fail "the manifest was edited" "$(cat "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST")"; fi
    fi
done

cp "$bundled_manifest" "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST"
jq 'del(.revision)' "$bundled_manifest" > "$STUB_SERVED_MANIFEST"
run_script "vector-archives use refuses a server's manifest that has no revision" \
    "$vector_archives" use planet-20270101
if expect_status 1 \
    && expect_contains "$output" "the manifest on https://tiles.example.invalid has no revision" "the error"; then
    if cmp -s "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST" "$bundled_manifest"; then pass
    else fail "the manifest was edited" "$(cat "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST")"; fi
fi

# Every manifest has its extras, though, if only as an empty list.
jq '.routes = [] | .extras = []' "$bundled_manifest" > "$STUB_SERVED_MANIFEST"
cp "$STUB_SERVED_MANIFEST" "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST"
run_script "vector-archives use leaves out a list of squares that has no archive" \
    "$vector_archives" use planet-20270101
if expect_status 0 \
    && expect_absent "$(cat "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST")" '"routes"' "the manifest" \
    && expect_contains "$(cat "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST")" '"extras": [' "the manifest"; then
    pass
fi

# prune reads a kind off the start of a name, so the hiking routes' archives
# are a kind of their own beside the routing graph's: each loses only one
# earlier than its own the server names, and a set the server names none of
# keeps everything.
cat > "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST" <<'EOF'
{
  "version": 1,
  "revision": 8,
  "basemaps": [
    { "name": "planet-20261118", "schema": 4, "maximumZoom": 15 }
  ],
  "extras": [
    { "name": "extras-20261120", "generation": 2, "minimumZoom": 4 }
  ],
  "routing": [
    { "name": "routing-20261129-00", "generation": 1, "zoom": 12 }
  ],
  "routes": [
    { "name": "routes-20261122-00", "generation": 1, "zoom": 11 }
  ]
}
EOF
cp "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST" "$STUB_SERVED_MANIFEST"
squares_prune_bucket="$bucket_work/squares-prune-bucket"
mkdir -p "$squares_prune_bucket"
for key in planet-20261118.pmtiles extras-20261120.pmtiles routing-20261115-00.pmtiles routing-20261129-00.pmtiles \
    routes-20261115-00.pmtiles routes-20261122-00.pmtiles trails-20261206-00.pmtiles manifest.json; do
    printf 'bytes' > "$squares_prune_bucket/$key"
done
STUB_BUCKET="$squares_prune_bucket" \
    run_script "vector-archives prune tells the hiking routes' archives from the routing graph's" \
    "$vector_archives" prune
if expect_status 0 \
    && expect_contains "$output" "deleted routing-20261115-00.pmtiles" "the output" \
    && expect_contains "$output" "deleted routes-20261115-00.pmtiles" "the output" \
    && expect_contains "$output" "kept trails-20261206-00.pmtiles (5 bytes): the server names no later archive of its kind" \
        "the output"; then
    remaining="$(cd "$squares_prune_bucket" && find . -type f | sed 's|^\./||' | LC_ALL=C sort | tr '\n' ' ')"
    if [[ "$remaining" != "extras-20261120.pmtiles manifest.json planet-20261118.pmtiles routes-20261122-00.pmtiles routing-20261129-00.pmtiles trails-20261206-00.pmtiles " ]]; then
        fail "the bucket holds the wrong archives afterwards" "$remaining"
    else
        pass
    fi
fi
cp "$bucket_work/before-squares.json" "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST"

# prune treats the routing archives as a kind of their own: an earlier one
# than the server names goes, and a later one is an upload not yet named.
cp "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST" "$STUB_SERVED_MANIFEST"
routing_prune_bucket="$bucket_work/routing-prune-bucket"
mkdir -p "$routing_prune_bucket"
for key in planet-20261001.pmtiles planet-20261118.pmtiles extras-20261120.pmtiles routing-20261115-00.pmtiles \
    routing-20261129-00.pmtiles routing-20261206-00.pmtiles manifest.json; do
    printf 'bytes' > "$routing_prune_bucket/$key"
done
STUB_BUCKET="$routing_prune_bucket" \
    run_script "vector-archives prune deletes a routing archive the server has moved past, and keeps a later one" \
    "$vector_archives" prune
if expect_status 0 \
    && expect_contains "$output" "deleted routing-20261115-00.pmtiles" "the output" \
    && expect_contains "$output" "kept routing-20261206-00.pmtiles (5 bytes): the server names no later archive of its kind" \
        "the output"; then
    if [[ -f "$routing_prune_bucket/routing-20261129-00.pmtiles" ]]; then
        pass
    else
        fail "the routing archive the server names was deleted"
    fi
fi
cp "$bucket_work/before.json" "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST"

# The bucket holds the archives both manifests name, one only this manifest
# names (uploaded, not yet published), one neither names, the manifest and a
# country, of which prune deletes the one neither names alone.
sed 's/"extras-20261120"/"extras-20261119"/' "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST" > "$STUB_SERVED_MANIFEST"
mkdir -p "$STUB_BUCKET/countries"
# A later basemap neither manifest names yet is an upload on its way to a
# `use`, perhaps in another checkout, and is kept with it.
for key in planet-20261001.pmtiles planet-20261117.pmtiles planet-20261125.pmtiles extras-20261118.pmtiles \
    extras-20261119.pmtiles extras-20261120.pmtiles manifest.json countries/SI-20261117.pmtiles; do
    printf 'bytes' > "$STUB_BUCKET/$key"
done
run_script "vector-archives prune --dry-run deletes nothing" "$vector_archives" prune --dry-run
if expect_status 0 \
    && expect_contains "$output" "would delete planet-20261117.pmtiles (5 bytes)" "the output" \
    && expect_absent "$calls" "-X DELETE" "the requests"; then
    pass
fi

run_script "vector-archives prune deletes the archives the server has moved past that neither manifest names" \
    "$vector_archives" prune
if expect_status 0 \
    && expect_contains "$output" "deleted planet-20261117.pmtiles" "the output" \
    && expect_contains "$output" "deleted extras-20261118.pmtiles" "the output" \
    && expect_contains "$output" "kept planet-20261125.pmtiles (5 bytes): the server names no later archive of its kind" \
        "the output"; then
    remaining="$(cd "$STUB_BUCKET" && find . -type f | sed 's|^\./||' | LC_ALL=C sort | tr '\n' ' ')"
    kept="countries/SI-20261117.pmtiles extras-20261119.pmtiles extras-20261120.pmtiles manifest.json"
    if [[ "$remaining" != "$kept planet-20261001.pmtiles planet-20261118.pmtiles planet-20261125.pmtiles " ]]; then
        fail "the bucket holds the wrong archives afterwards" "$remaining"
    else
        pass
    fi
fi

rm "$STUB_BUCKET/planet-20261118.pmtiles"
run_script "vector-archives prune deletes nothing while the server's manifest names an archive the bucket lacks" \
    "$vector_archives" prune
if expect_status 1 \
    && expect_contains "$output" "names planet-20261118, which stub-bucket does not hold" "the error" \
    && expect_absent "$calls" "-X DELETE" "the requests"; then
    pass
fi

# Each manifest names extras the other does not, and one of the two is not a
# whole manifest. Read as naming nothing, or no extras, it would have prune
# delete the extras the apps, or the checkout's next publish, draw from.
printf 'bytes' > "$STUB_BUCKET/planet-20261118.pmtiles"
printf 'bytes' > "$STUB_BUCKET/extras-20261121.pmtiles"
cp "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST" "$bucket_work/checkout.json"
sed 's/"extras-20261120"/"extras-20261121"/' "$bucket_work/checkout.json" > "$bucket_work/server.json"
for whose in server checkout; do
    for broken in "cut short" empty "written twice" "of revision 04" "of a later version" "without a revision" \
        "without a basemap" "without its extras" "with extras of no generation" "with extras that are no list" \
        "with extras that have no name" "with routes that are no list"; do
        cp "$bucket_work/server.json" "$STUB_SERVED_MANIFEST"
        cp "$bucket_work/checkout.json" "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST"
        if [[ "$whose" == server ]]; then
            file="$STUB_SERVED_MANIFEST" what="the manifest on https://tiles.example.invalid"
        else
            file="$OPENHIKES_VECTOR_ARCHIVE_MANIFEST" what="$OPENHIKES_VECTOR_ARCHIVE_MANIFEST"
        fi
        reason="$what is not a version 1 manifest"
        whole="$(cat "$file")"
        case "$broken" in
            "cut short") head -c 60 <<< "$whole" > "$file" ;;
            empty) : > "$file" ;;
            "written twice") printf '%s\n%s\n' "$whole" "$whole" > "$file" ;;
            "of revision 04") sed 's/"revision": /"revision": 0/' <<< "$whole" > "$file" ;;
            "of a later version") jq '.version = 2' <<< "$whole" > "$file" ;;
            "without a revision") jq 'del(.revision)' <<< "$whole" > "$file"; reason="$what has no revision" ;;
            "without a basemap") jq '.basemaps = []' <<< "$whole" > "$file"; reason="$what names no basemap" ;;
            "without its extras") jq 'del(.extras)' <<< "$whole" > "$file"; reason="$what has no extras" ;;
            "with extras of no generation")
                jq 'del(.extras[0].generation)' <<< "$whole" > "$file"; reason="extras 0 in $what has no generation" ;;
            "with extras that are no list") jq '.extras = 0' <<< "$whole" > "$file"; reason="$what has no extras" ;;
            "with extras that have no name")
                jq 'del(.extras[0].name)' <<< "$whole" > "$file"; reason="extras 0 in $what has no name" ;;
            "with routes that are no list") jq '.routes = "none"' <<< "$whole" > "$file"; reason="$what has no routes" ;;
        esac
        run_script "vector-archives prune deletes nothing when the $whose's manifest is $broken" "$vector_archives" prune
        if expect_status 1 \
            && expect_contains "$output" "$reason" "the error" \
            && expect_contains "$output" "prune nothing without it" "the error" \
            && expect_absent "$calls" "-X DELETE" "the requests"; then
            pass
        fi
    done
done
cp "$bucket_work/checkout.json" "$OPENHIKES_VECTOR_ARCHIVE_MANIFEST"
rm -f "$STUB_BUCKET/planet-20261118.pmtiles" "$STUB_BUCKET/extras-20261121.pmtiles"
