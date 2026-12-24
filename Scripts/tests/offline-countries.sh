#!/usr/bin/env bash

source "$(dirname "${BASH_SOURCE[0]}")/support.sh"

# `selftest` cuts a made-up world with the app's PMTiles reader and country
# manifest, compiled as they stand, and reads the cut back. The tool is compiled
# into the work directory, and nothing here reaches the bucket.
offline_countries="$repository_root/Scripts/offline-countries.sh"
export OPENHIKES_OFFLINE_COUNTRIES_BUILD="$work/offline-countries"
run_script "offline-countries selftest cuts an archive with the app's reader and reads it back" \
    "$offline_countries" selftest
if expect_status 0 \
    && expect_contains "$output" "offline-countries: selftest passed" "the output"; then
    pass
fi

# Natural Earth's files for the cases below: two whole countries, and a region
# or two of each country Scripts/lib/offline-countries.json splits, all the same
# triangle.
area_files="$work/offline-countries-areas"
mkdir -p "$area_files"
write_features() {
    local file="$1" properties features=""
    shift
    for properties in "$@"; do
        features+="${features:+,}{\"properties\": {$properties}, \"geometry\": {\"type\": \"Polygon\","
        features+="\"coordinates\": [[[14, 46], [15, 46], [15, 47], [14, 46]]]}}"
    done
    printf '{"features": [%s]}\n' "$features" > "$file"
}
write_features "$area_files/countries.geojson" '"ISO_A2_EH": "AT"' '"ISO_A2_EH": "SI"'
write_features "$area_files/regions.geojson" '"iso_a2": "CA", "iso_3166_2": "CA-BC"' \
    '"iso_a2": "RU", "iso_3166_2": "RU-MOW"' '"iso_a2": "US", "iso_3166_2": "US-CA"' \
    '"iso_a2": "US", "iso_3166_2": "US-CO"'
area_options=(--countries "$repository_root/Scripts/lib/offline-countries.json"
    --outlines "$area_files/countries.geojson" --regions "$area_files/regions.geojson")

# A margin that is no number, or is left out, stops the run before any archive
# is opened: cut along another, an area would be written down with a margin it
# does not have. One that is a number goes on, here to the archive that is not
# there.
offline_tool="$OPENHIKES_OFFLINE_COUNTRIES_BUILD/offline-countries"
for margin in 5,5 "5 km" ""; do
    run_script "offline-countries refuses a margin of '$margin' for the map" \
        "$offline_tool" build --planet "$work/no-archive.pmtiles" --margin-km "$margin"
    if expect_status 1 \
        && expect_contains "$output" "--margin-km is $margin, not a number of kilometres" "the error"; then
        pass
    fi
done
for margin in 3 5.5; do
    run_script "offline-countries takes a margin of $margin for the map" \
        "$offline_tool" build --planet "$work/no-archive.pmtiles" --margin-km "$margin" "${area_options[@]}"
    if expect_status 1 \
        && expect_absent "$output" "not a number of kilometres" "the error" \
        && expect_contains "$output" "no-archive.pmtiles" "the error"; then
        pass
    fi
done
# One value is enough to show that a set's margin is read as the map's is.
for margin_of in trails elevation routing places; do
    run_script "offline-countries refuses a margin of '5,5' for the $margin_of" \
        "$offline_tool" "$margin_of" "--$margin_of" "$work/no-archive.pmtiles" "--$margin_of-margin-km" 5,5
    if expect_status 1 \
        && expect_contains "$output" "--$margin_of-margin-km is 5,5, not a number of kilometres" "the error"; then
        pass
    fi
done
run_script "offline-countries names the map's margin when it is not given" \
    "$offline_tool" build --planet "$work/no-archive.pmtiles"
if expect_status 1 && expect_contains "$output" "--margin-km is required" "the error"; then
    pass
fi
for cut_command in "build --margin-km 3" trails; do
    # shellcheck disable=SC2086
    run_script "offline-countries ${cut_command%% *} names a set's margin when it is not given" \
        "$offline_tool" $cut_command --planet "$work/no-archive.pmtiles" --trails "$work/no-archive.pmtiles"
    if expect_status 1 && expect_contains "$output" "--trails-margin-km is required" "the error"; then
        pass
    fi
done

# A code that is no area's stops every cut before its archive is opened, named,
# even beside a good one: left out in silence, its area would read as cut. For a
# set of squares, which only goes beside a build, so does one of an area the
# server has no build of. A split country's code stands for its regions, here
# the one the server lists.
cat > "$area_files/listed.json" <<'EOF'
{"version": 1, "countries": [{"id": "US-CA", "group": "US", "build": "20261117", "schema": 4, "names": {},
  "bounds": {"west": 14, "south": 46, "east": 15, "north": 47}, "outline": [], "files": []}]}
EOF
for cut_command in build trails elevation routing places; do
    cut_arguments=("$cut_command" "${area_options[@]}" --manifest "$area_files/listed.json" --out "$area_files/out"
        --margin-km 3 --planet "$work/no-archive.pmtiles")
    only=US,ZZ,QQ refusal='no area goes by "ZZ", "QQ";'
    if [[ "$cut_command" != build ]]; then
        cut_arguments+=("--$cut_command" "$work/no-archive.pmtiles" "--$cut_command-margin-km" 5)
        only=US,SI,ZZ refusal='the server lists no build of "SI", "ZZ" to add to;'
    fi
    run_script "offline-countries $cut_command names every code it has nothing to cut for" \
        "$offline_tool" "${cut_arguments[@]}" --only "$only"
    if expect_status 1 && expect_contains "$output" "$refusal" "the error"; then pass; fi
    run_script "offline-countries $cut_command takes a split country's code" \
        "$offline_tool" "${cut_arguments[@]}" --only US
    if expect_status 1 && expect_contains "$output" "no-archive.pmtiles" "the error"; then pass; fi
done

run_script "offline-countries prints its usage for a command it does not know" \
    "$offline_countries" upload-everything
if expect_status 2 \
    && expect_contains "$output" "Scripts/offline-countries.sh selftest" "the usage"; then
    pass
fi

# The upload publishes each file's SHA-256 in the manifest, and the app throws
# away a download that does not match it, so a name already in the bucket is
# reused only for the same bytes. `curl` is a stub again, answering a HEAD
# with the headers in STUB_CURL_HEADERS (a 404 when empty), and every HEAD
# after the first with STUB_CURL_HEADERS_THEN where that is set, a GET of an
# archive with STUB_CURL_BODY, the manifest's GET with a 404, and the PUTs in
# turn with the codes in STUB_CURL_PUTS (the last one again once they run
# out; 200 when it is empty), as `-w "%{http_code}"` prints them.
cat > "$stub_bin/curl" <<'STUB'
#!/usr/bin/env bash
printf 'curl %s\n' "$*" >> "$STUB_CALL_LOG"
if [[ " $* " == *" -I "* ]]; then
    if [[ -n "${STUB_CURL_HEADERS_THEN:-}" ]] && (( $(grep -c -- ' -I ' "$STUB_CALL_LOG") > 1 )); then
        printf '%b' "$STUB_CURL_HEADERS_THEN"
    else
        printf '%b' "${STUB_CURL_HEADERS:-HTTP/1.1 404 Not Found\r\n\r\n}"
    fi
elif [[ " $* " == *" -T "* ]]; then
    read -r -a answers <<< "${STUB_CURL_PUTS:-200}"
    put="$(grep -c -- ' -T ' "$STUB_CALL_LOG")"
    (( put <= ${#answers[@]} )) || put="${#answers[@]}"
    printf '%s' "${answers[put - 1]}"
elif [[ " $* " == *"manifest.json"* ]]; then
    printf '404'
elif [[ " $* " == *".pmtiles"* ]]; then
    printf '%s' "$STUB_CURL_BODY"
else
    echo "stub curl: no answer for '$*'" >&2
    exit 64
fi
STUB
chmod +x "$stub_bin/curl"
countries_work="$work/offline-countries-upload"
mkdir -p "$countries_work/out"
printf 'archive' > "$countries_work/out/SI-20261117.pmtiles"
country_sha256="$(shasum -a 256 "$countries_work/out/SI-20261117.pmtiles" | cut -d ' ' -f 1)"
cat > "$countries_work/out/manifest.json" <<EOF
{"version": 1, "countries": [{"id": "SI", "build": "20261117", "schema": 4, "names": {},
  "bounds": {"west": 13.3, "south": 45.4, "east": 16.6, "north": 46.9},
  "outline": [[[13.3, 45.4], [16.6, 45.4], [16.6, 46.9], [13.3, 46.9], [13.3, 45.4]]],
  "files": [{"role": "basemap", "path": "countries/SI-20261117.pmtiles", "bytes": 7,
    "sha256": "$country_sha256", "minimumZoom": 0, "maximumZoom": 15}]}]}
EOF
cp "$r2_keys" "$countries_work/r2.env"

OPENHIKES_R2_ENV="$countries_work/r2.env" OPENHIKES_R2_MIB_PER_SECOND=40 \
    run_script "offline-countries upload names a new archive's SHA-256 beside it, no faster than it is told" \
    "$offline_countries" upload "$countries_work/out"
if expect_status 0 \
    && expect_contains "$calls" "-H x-amz-meta-sha256: $country_sha256 -T $countries_work/out/SI-20261117.pmtiles" \
        "the upload" \
    && expect_contains "$calls" "--limit-rate 41943040" "the upload" \
    && expect_contains "$output" "wrote countries/manifest.json" "the output"; then
    pass
fi

OPENHIKES_R2_ENV="$countries_work/r2.env" \
    STUB_CURL_HEADERS="HTTP/1.1 200 OK\r\nContent-Length: 7\r\nx-amz-meta-sha256: $country_sha256\r\n\r\n" \
    run_script "offline-countries upload reuses an archive the bucket names the same SHA-256 for" \
    "$offline_countries" upload "$countries_work/out"
if expect_status 0 \
    && expect_contains "$output" "countries/SI-20261117.pmtiles is already there" "the output" \
    && expect_absent "$calls" "-T $countries_work/out/SI-20261117.pmtiles" "the requests" \
    && expect_absent "$calls" "-f https://" "the requests" \
    && expect_contains "$output" "wrote countries/manifest.json" "the output"; then
    pass
fi

OPENHIKES_R2_ENV="$countries_work/r2.env" \
    STUB_CURL_HEADERS="HTTP/1.1 200 OK\r\nContent-Length: 7\r\n\r\n" STUB_CURL_BODY="archive" \
    run_script "offline-countries upload reads back an archive put there without its SHA-256, and reuses the same bytes" \
    "$offline_countries" upload "$countries_work/out"
if expect_status 0 \
    && expect_contains "$calls" "-f https://stub-account.r2.cloudflarestorage.com/stub-bucket/countries/SI-20261117.pmtiles" \
        "the requests" \
    && expect_contains "$output" "countries/SI-20261117.pmtiles is already there" "the output"; then
    pass
fi

OPENHIKES_R2_ENV="$countries_work/r2.env" \
    STUB_CURL_HEADERS="HTTP/1.1 200 OK\r\nContent-Length: 7\r\n\r\n" STUB_CURL_BODY="ARCHIVE" \
    run_script "offline-countries upload refuses an archive the bucket holds with other bytes of the same size" \
    "$offline_countries" upload "$countries_work/out"
if expect_status 1 \
    && expect_contains "$output" "countries/SI-20261117.pmtiles is in the bucket with other bytes" "the error" \
    && expect_absent "$calls" "manifest.json" "the requests"; then
    pass
fi

OPENHIKES_R2_ENV="$countries_work/r2.env" \
    STUB_CURL_HEADERS="HTTP/1.1 200 OK\r\nContent-Length: 7\r\nx-amz-meta-sha256: 0000\r\n\r\n" \
    run_script "offline-countries upload refuses an archive the bucket names another SHA-256 for" \
    "$offline_countries" upload "$countries_work/out"
if expect_status 1 \
    && expect_contains "$output" "countries/SI-20261117.pmtiles is in the bucket with other bytes" "the error" \
    && expect_absent "$calls" "manifest.json" "the requests"; then
    pass
fi

# HTTP/2 names its headers in lower case and gives its status no words.
OPENHIKES_R2_ENV="$countries_work/r2.env" \
    STUB_CURL_HEADERS="HTTP/2 200 \r\ncontent-length: 7\r\nx-amz-meta-sha256: $country_sha256\r\n\r\n" \
    run_script "offline-countries upload reads an answer over HTTP/2" \
    "$offline_countries" upload "$countries_work/out"
if expect_status 0 \
    && expect_contains "$output" "countries/SI-20261117.pmtiles is already there" "the output" \
    && expect_absent "$calls" "-T $countries_work/out/SI-20261117.pmtiles" "the requests"; then
    pass
fi

busy="HTTP/1.1 503 Service Unavailable\r\nContent-Length: 0\r\n\r\n"
OPENHIKES_R2_ENV="$countries_work/r2.env" \
    STUB_CURL_HEADERS="${busy}HTTP/1.1 200 OK\r\nContent-Length: 7\r\nx-amz-meta-sha256: $country_sha256\r\n\r\n" \
    run_script "offline-countries upload goes by R2's last answer to a HEAD it had to ask again" \
    "$offline_countries" upload "$countries_work/out"
if expect_status 0 \
    && expect_contains "$output" "countries/SI-20261117.pmtiles is already there" "the output" \
    && expect_absent "$calls" "-T $countries_work/out/SI-20261117.pmtiles" "the requests"; then
    pass
fi

OPENHIKES_R2_ENV="$countries_work/r2.env" STUB_CURL_HEADERS="${busy}HTTP/1.1 403 Forbidden\r\n\r\n" \
    run_script "offline-countries upload stops at a HEAD that R2 refuses once asked again" \
    "$offline_countries" upload "$countries_work/out"
if expect_status 1 \
    && expect_contains "$output" "R2 answered 403 when asked for countries/SI-20261117.pmtiles" "the error" \
    && expect_absent "$calls" " -T " "the requests"; then
    pass
fi

# The bucket's answer without the size the caller needs is no match.
OPENHIKES_R2_ENV="$countries_work/r2.env" STUB_CURL_HEADERS="HTTP/1.1 200 OK\r\n\r\n" \
    run_script "offline-countries upload refuses an answer that names no size" \
    "$offline_countries" upload "$countries_work/out"
if expect_status 1 \
    && expect_contains "$output" "is in the bucket at  bytes" "the error" \
    && expect_absent "$calls" " -T " "the requests"; then
    pass
fi

# R2 answers a 500 now and then across a world of uploads. The upload asks
# again, and gives up only on a server that keeps failing.
OPENHIKES_R2_ENV="$countries_work/r2.env" OPENHIKES_R2_RETRY_SECONDS=0 STUB_CURL_PUTS="500 200" \
    run_script "offline-countries upload asks R2 again after a server error" \
    "$offline_countries" upload "$countries_work/out"
if expect_status 0 \
    && expect_contains "$output" "uploaded countries/SI-20261117.pmtiles" "the output" \
    && expect_contains "$output" "wrote countries/manifest.json" "the output"; then
    if [[ "$(grep -c -- "-T $countries_work/out/SI-20261117.pmtiles" <<< "$calls")" != 2 ]]; then
        fail "the archive was not sent twice" "$calls"
    else
        pass
    fi
fi

# A connection that closes after R2's `100 Continue` leaves curl a status of 100
# and no answer: asked again, as a failed connection is.
OPENHIKES_R2_ENV="$countries_work/r2.env" OPENHIKES_R2_RETRY_SECONDS=0 STUB_CURL_PUTS="100 200" \
    run_script "offline-countries upload asks R2 again after a connection closed on 100 Continue" \
    "$offline_countries" upload "$countries_work/out"
if expect_status 0 \
    && expect_contains "$output" "uploaded countries/SI-20261117.pmtiles" "the output" \
    && expect_contains "$output" "wrote countries/manifest.json" "the output"; then
    if [[ "$(grep -c -- "-T $countries_work/out/SI-20261117.pmtiles" <<< "$calls")" != 2 ]]; then
        fail "the archive was not sent twice" "$calls"
    else
        pass
    fi
fi

OPENHIKES_R2_ENV="$countries_work/r2.env" OPENHIKES_R2_RETRY_SECONDS=0 STUB_CURL_PUTS="500 412 200" \
    STUB_CURL_HEADERS_THEN="HTTP/1.1 200 OK\r\nContent-Length: 7\r\nx-amz-meta-sha256: $country_sha256\r\n\r\n" \
    run_script "offline-countries upload takes a retry's 412 as its own attempt landing when the digest is this file's" \
    "$offline_countries" upload "$countries_work/out"
if expect_status 0 \
    && expect_contains "$output" "uploaded countries/SI-20261117.pmtiles" "the output" \
    && expect_contains "$output" "wrote countries/manifest.json" "the output"; then
    pass
fi

OPENHIKES_R2_ENV="$countries_work/r2.env" OPENHIKES_R2_RETRY_SECONDS=0 STUB_CURL_PUTS="500" \
    run_script "offline-countries upload gives up on a server that keeps failing" \
    "$offline_countries" upload "$countries_work/out"
if expect_status 1 \
    && expect_contains "$output" "R2 answered 500 to the upload of countries/SI-20261117.pmtiles" "the error" \
    && expect_absent "$calls" "manifest.json" "the requests"; then
    pass
fi

# A cut that adds a file to a build already up (`trails`) lists the build's
# other files without holding them, so the bucket has to hold each of those
# as listed, and only the new one goes up.
mkdir -p "$countries_work/trails"
printf 'trails' > "$countries_work/trails/SI-trails-20261117.pmtiles"
trails_sha256="$(shasum -a 256 "$countries_work/trails/SI-trails-20261117.pmtiles" | cut -d ' ' -f 1)"
cat > "$countries_work/trails/manifest.json" <<EOF
{"version": 1, "countries": [{"id": "SI", "build": "20261117", "schema": 4, "names": {},
  "bounds": {"west": 13.3, "south": 45.4, "east": 16.6, "north": 46.9},
  "outline": [[[13.3, 45.4], [16.6, 45.4], [16.6, 46.9], [13.3, 46.9], [13.3, 45.4]]],
  "files": [{"role": "basemap", "path": "countries/SI-20261117.pmtiles", "bytes": 7,
    "sha256": "$country_sha256", "minimumZoom": 0, "maximumZoom": 15},
   {"role": "trails", "path": "countries/SI-trails-20261117.pmtiles", "bytes": 6,
    "sha256": "$trails_sha256", "minimumZoom": 11, "maximumZoom": 11}]}]}
EOF
OPENHIKES_R2_ENV="$countries_work/r2.env" \
    STUB_CURL_HEADERS="HTTP/1.1 200 OK\r\nContent-Length: 7\r\nx-amz-meta-sha256: $country_sha256\r\n\r\n" \
    STUB_CURL_HEADERS_THEN="HTTP/1.1 404 Not Found\r\n\r\n" \
    run_script "offline-countries upload puts up the file a cut adds, beside the build's others in the bucket" \
    "$offline_countries" upload "$countries_work/trails"
if expect_status 0 \
    && expect_contains "$output" "countries/SI-20261117.pmtiles is already there" "the output" \
    && expect_contains "$calls" "-H x-amz-meta-sha256: $trails_sha256 -T $countries_work/trails/SI-trails-20261117.pmtiles" \
        "the upload" \
    && expect_contains "$output" "wrote countries/manifest.json" "the output"; then
    pass
fi

for answer in "HTTP/1.1 404 Not Found\r\n\r\n" \
    "HTTP/1.1 200 OK\r\nContent-Length: 7\r\nx-amz-meta-sha256: 0000\r\n\r\n"; do
    OPENHIKES_R2_ENV="$countries_work/r2.env" STUB_CURL_HEADERS="$answer" \
        run_script "offline-countries upload refuses to list a file it does not hold that the bucket lacks or holds otherwise" \
        "$offline_countries" upload "$countries_work/trails"
    if expect_status 1 \
        && expect_contains "$output" "SI-20261117.pmtiles" "the error" \
        && expect_absent "$calls" " -T " "the requests"; then
        pass
    fi
done

# The upload merges its build into the server's manifest, where an area's
# build only ever rises: prune deletes the files of a build the manifest has
# moved past, so a manifest that went back to one would list deleted files.
sed 's/20261117/20261118/g' "$countries_work/out/manifest.json" > "$countries_work/later.json"
run_script "offline-countries merge puts a later build over the server's" \
    "$OPENHIKES_OFFLINE_COUNTRIES_BUILD/offline-countries" merge --server "$countries_work/out/manifest.json" \
    --build "$countries_work/later.json" --out "$countries_work/merged.json"
if expect_status 0 \
    && expect_contains "$(cat "$countries_work/merged.json")" '"build":"20261118"' "the merged manifest"; then
    pass
fi

# A directory cut before `trails` was added to its build still uploads, every
# file it holds being the bucket's: merged as it is, it would take the trails
# off the list while their file stayed in the bucket.
run_script "offline-countries merge keeps a file the server lists for the same build" \
    "$OPENHIKES_OFFLINE_COUNTRIES_BUILD/offline-countries" merge --server "$countries_work/trails/manifest.json" \
    --build "$countries_work/out/manifest.json" --out "$countries_work/same-build.json"
if expect_status 0; then
    same_build_roles="$(grep -o '"role":"[a-z-]*"' "$countries_work/same-build.json" | tr '\n' ' ')"
    if [[ "$same_build_roles" == '"role":"basemap" "role":"trails" ' ]]; then
        pass
    else
        fail "the merged manifest does not list the basemap and the trails, once each" "$same_build_roles"
    fi
fi

head -c 40 "$countries_work/later.json" > "$countries_work/cut-short.json"
run_script "offline-countries merge refuses a server manifest it cannot read, rather than starting from none" \
    "$OPENHIKES_OFFLINE_COUNTRIES_BUILD/offline-countries" merge --server "$countries_work/cut-short.json" \
    --build "$countries_work/later.json" --out "$countries_work/unread.json"
if expect_status 1; then
    if [[ -f "$countries_work/unread.json" ]]; then
        fail "a merged manifest was written" "$(cat "$countries_work/unread.json")"
    else
        pass
    fi
fi

# The app reads a file of a role it does not know out of the list, but the
# tool writes the list back: read that way, the merge of one area would drop
# that file from every other.
routes_file='{"role": "routes", "path": "countries\/SI-routes-20261117.pmtiles", "bytes": 5,'
routes_file+=' "sha256": "9f86d081", "minimumZoom": 0, "maximumZoom": 14}'
sed "s/\"files\": \\[{/\"files\": [$routes_file, {/" \
    "$countries_work/out/manifest.json" > "$countries_work/routes.json"
sed 's/"SI"/"AT"/; s/SI-20261117/AT-20261117/' "$countries_work/out/manifest.json" > "$countries_work/austria.json"
run_script "offline-countries merge refuses a server manifest with a file of a role it does not know" \
    "$OPENHIKES_OFFLINE_COUNTRIES_BUILD/offline-countries" merge --server "$countries_work/routes.json" \
    --build "$countries_work/austria.json" --out "$countries_work/dropped.json"
if ! grep -q '"role": "routes"' "$countries_work/routes.json"; then
    fail "the server manifest the case reads has no routes file" "$(cat "$countries_work/routes.json")"
elif expect_status 1; then
    if [[ -f "$countries_work/dropped.json" ]]; then
        fail "a merged manifest was written" "$(cat "$countries_work/dropped.json")"
    else
        pass
    fi
fi

rm -f "$countries_work/merged.json"
run_script "offline-countries merge refuses a build earlier than the server's" \
    "$OPENHIKES_OFFLINE_COUNTRIES_BUILD/offline-countries" merge --server "$countries_work/later.json" \
    --build "$countries_work/out/manifest.json" --out "$countries_work/merged.json"
if expect_status 1 \
    && expect_contains "$output" "the server lists build 20261118 of SI, later than this 20261117" "the error"; then
    if [[ -f "$countries_work/merged.json" ]]; then
        fail "a merged manifest was written"
    else
        pass
    fi
fi

# `publish` goes on from the areas it has listed done, so every run of one list
# has to cut from the same files along the same margin into the same bucket,
# or one build would mix two. Each case stops before it cuts anything: the
# list's settings are refused, or the tool, built into a directory of its own,
# fails to compile, which must stop the run rather than read as no areas left.
publish_build="$work/offline-countries-publish"
bundled_manifest="$repository_root/OpenHikes/Tiles/Vector/VectorTileArchiveManifest.json"
publish_list="$publish_build/publish-$(plutil -extract basemaps.0.name raw -o - "$bundled_manifest")"
publish_list+="-$(plutil -extract extras.0.name raw -o - "$bundled_manifest")"
mkdir -p "$publish_list"
printf 'planet' > "$publish_build/planet.pmtiles"
printf 'extras' > "$publish_build/extras.pmtiles"
printf 'trails' > "$publish_build/trails.pmtiles"
printf 'elevation' > "$publish_build/elevation.pmtiles"
printf 'routing' > "$publish_build/routing.pmtiles"
printf 'places' > "$publish_build/places.pmtiles"
printf 'AT\n' > "$publish_list/done.txt"
publish_settings="$(printf '%s\n' "planet $publish_build/planet.pmtiles, 6 bytes" \
    "extras $publish_build/extras.pmtiles, 6 bytes" "margin 3 km" \
    "trails $publish_build/trails.pmtiles, 6 bytes" "trails margin 50 km" \
    "elevation $publish_build/elevation.pmtiles, 9 bytes" "elevation margin 5 km" \
    "routing $publish_build/routing.pmtiles, 7 bytes" "routing margin 5 km" \
    "places $publish_build/places.pmtiles, 6 bytes" "places margin 15 km" \
    "bucket stub-account/stub-bucket")"
printf '%s\n' "$publish_settings" > "$publish_list/settings.txt"

OPENHIKES_R2_ENV="$countries_work/r2.env" OPENHIKES_OFFLINE_COUNTRIES_BUILD="$publish_build" \
    run_script "offline-countries publish refuses to go on with another margin than the list was started with" \
    "$offline_countries" publish --planet "$publish_build/planet.pmtiles" --extras "$publish_build/extras.pmtiles" \
    --trails "$publish_build/trails.pmtiles" --elevation "$publish_build/elevation.pmtiles" \
    --routing "$publish_build/routing.pmtiles" --places "$publish_build/places.pmtiles" --margin-km 5
if expect_status 1 \
    && expect_contains "$output" "lists areas put up with other settings than these" "the error" \
    && expect_contains "$output" "margin 5 km" "the error" \
    && expect_contains "$output" "margin 3 km" "the error" \
    && expect_absent "$output" "areas to publish" "the output"; then
    pass
fi

rm "$publish_list/settings.txt"
OPENHIKES_R2_ENV="$countries_work/r2.env" OPENHIKES_OFFLINE_COUNTRIES_BUILD="$publish_build" \
    run_script "offline-countries publish refuses a list of areas with no settings beside it" \
    "$offline_countries" publish --planet "$publish_build/planet.pmtiles" --extras "$publish_build/extras.pmtiles" \
    --trails "$publish_build/trails.pmtiles" --elevation "$publish_build/elevation.pmtiles" \
    --routing "$publish_build/routing.pmtiles" --places "$publish_build/places.pmtiles"
if expect_status 1 \
    && expect_contains "$output" "(none recorded)" "the error" \
    && expect_absent "$output" "areas to publish" "the output"; then
    pass
fi

printf '%s\n' "$publish_settings" > "$publish_list/settings.txt"
printf '#!/bin/sh\nexit 1\n' > "$stub_bin/swiftc"
chmod +x "$stub_bin/swiftc"
OPENHIKES_R2_ENV="$countries_work/r2.env" OPENHIKES_OFFLINE_COUNTRIES_BUILD="$publish_build" \
    run_script "offline-countries publish stops when it cannot list the areas" \
    "$offline_countries" publish --planet "$publish_build/planet.pmtiles" --extras "$publish_build/extras.pmtiles" \
    --trails "$publish_build/trails.pmtiles" --elevation "$publish_build/elevation.pmtiles" \
    --routing "$publish_build/routing.pmtiles" --places "$publish_build/places.pmtiles"
rm "$stub_bin/swiftc"
if expect_status 1 \
    && expect_contains "$output" "the tool did not compile" "the error" \
    && expect_contains "$output" "could not list the areas; nothing was published" "the error" \
    && expect_absent "$output" "every area is up" "the output"; then
    pass
fi

# Which file and which margin of each set reach the tool, from `publish`
# through `build`, and from the command that adds a set to the areas already
# listed. `swiftc` writes a recording tool, whose `--name value` pairs are
# logged sorted, and which leaves `areas` to the real one; `curl` answers a
# HEAD with a 404 and everything else with a 200; and `shasum` vouches for the
# cases' own files in place of Natural Earth's, in a home folder of their own.
cat > "$stub_bin/swiftc" <<'STUB'
#!/usr/bin/env bash
while [[ "$1" != "-o" ]]; do shift; done
cat > "$2" <<'TOOL'
#!/usr/bin/env bash
command="$1"
shift
printf 'tool %s %s\n' "$command" "$(printf '%s\n' "$@" | paste -d ' ' - - | sort | tr '\n' ' ')" >> "$STUB_CALL_LOG"
case "$command" in
    areas) exec "$STUB_REAL_OFFLINE_TOOL" areas "$@" ;;
    build)
        while [[ "$1" != "--out" ]]; do shift; done
        mkdir -p "$2"
        printf '{}' > "$2/manifest.json"
        printf 'archive' > "$2/SI-20261117.pmtiles"
        ;;
    files) printf 'countries/SI-20261117.pmtiles\t7\t%s\n' "$(printf 'archive' | /usr/bin/shasum -a 256 | cut -d ' ' -f 1)" ;;
esac
TOOL
chmod +x "$2"
STUB
cat > "$stub_bin/curl" <<'STUB'
#!/usr/bin/env bash
printf 'curl %s\n' "$*" >> "$STUB_CALL_LOG"
if [[ " $* " == *" -I "* ]]; then printf 'HTTP/1.1 404 Not Found\r\n\r\n'; else printf '200'; fi
STUB
cat > "$stub_bin/shasum" <<'STUB'
#!/usr/bin/env bash
case "$*" in
    *ne_50m_admin_0_countries-*) echo "$STUB_OUTLINES_SHA256  countries" ;;
    *ne_10m_admin_1_states_provinces-*) echo "$STUB_REGIONS_SHA256  regions" ;;
    *) exec /usr/bin/shasum "$@" ;;
esac
STUB
chmod +x "$stub_bin/swiftc" "$stub_bin/curl" "$stub_bin/shasum"
cut_work="$work/offline-countries-cut"
cut_cache="$cut_work/home/Library/Caches/OpenHikes/offline-countries"
mkdir -p "$cut_cache"
cp "$area_files/countries.geojson" "$cut_cache/ne_50m_admin_0_countries-5.1.2.geojson"
cp "$area_files/regions.geojson" "$cut_cache/ne_10m_admin_1_states_provinces-5.1.2.geojson"
run_cut() {
    STUB_OUTLINES_SHA256="$(sed -n 's/^outlines_sha256="\(.*\)"$/\1/p' "$offline_countries")" \
        STUB_REGIONS_SHA256="$(sed -n 's/^regions_sha256="\(.*\)"$/\1/p' "$offline_countries")" \
        STUB_REAL_OFFLINE_TOOL="$offline_tool" HOME="$cut_work/home" OPENHIKES_R2_ENV="$countries_work/r2.env" \
        OPENHIKES_OFFLINE_COUNTRIES_BUILD="$cut_work/build" run_script "$@"
}
publish_command=("$offline_countries" publish --batch 3 --margin-km 4
    --planet "$publish_build/planet.pmtiles" --extras "$publish_build/extras.pmtiles"
    --trails "$publish_build/trails.pmtiles" --trails-margin-km 41.5
    --elevation "$publish_build/elevation.pmtiles"
    --routing "$publish_build/routing.pmtiles" --routing-margin-km 7
    --places "$publish_build/places.pmtiles" --places-margin-km 16)

# Refused before the list is begun, a code that is no area's cannot end in
# "every area is up".
for only in ZZ SI,ZZ si SI,; do
    run_cut "offline-countries publish refuses '$only', which no area goes by" "${publish_command[@]}" --only "$only"
    if expect_status 1 \
        && expect_contains "$output" "no area goes by \"${only#SI,}\";" "the error" \
        && expect_absent "$output" "every area is up" "the output" \
        && expect_absent "$calls" "tool build" "the calls" \
        && expect_absent "$calls" " -T " "the calls"; then
        if compgen -G "$cut_work/build/publish-*" > /dev/null; then fail "began the list"; else pass; fi
    fi
done

run_cut "offline-countries publish cuts every batch from the files and margins it was given" \
    "${publish_command[@]}" --only US,SI,AT
if expect_status 0 \
    && expect_contains "$output" "4 areas to publish, 0 already up" "the output" \
    && expect_contains "$output" "4 of 4 published" "the output"; then
    cut_calls="$(grep '^tool build ' <<< "$calls")"
    cut_missing=""
    for expected in "--planet $publish_build/planet.pmtiles" "--extras $publish_build/extras.pmtiles" "--margin-km 4" \
        "--trails $publish_build/trails.pmtiles" "--trails-margin-km 41.5" \
        "--trails-name $(plutil -extract trails.0.name raw -o - "$bundled_manifest")" \
        "--elevation $publish_build/elevation.pmtiles" "--elevation-margin-km 5" \
        "--elevation-name $(plutil -extract elevation.0.name raw -o - "$bundled_manifest")" \
        "--routing $publish_build/routing.pmtiles" "--routing-margin-km 7" \
        "--routing-name $(plutil -extract routing.0.name raw -o - "$bundled_manifest")" \
        "--places $publish_build/places.pmtiles" "--places-margin-km 16" \
        "--places-name $(plutil -extract places.0.name raw -o - "$bundled_manifest")"; do
        [[ "$(grep -cF -- " $expected " <<< "$cut_calls")" == 2 ]] || cut_missing+="$expected"$'\n'
    done
    if [[ -n "$cut_missing" ]]; then
        fail "the two batches were not both cut with these" "$cut_missing$cut_calls"
    elif expect_contains "$cut_calls" " --only AT,SI,US-CA " "the first batch" \
        && expect_contains "$cut_calls" " --only US-CO " "the second batch"; then
        pass
    fi
fi

run_cut "offline-countries publish takes the code of an area it has put up already" "${publish_command[@]}" --only US,SI
if expect_status 0 \
    && expect_contains "$output" "0 areas to publish, 4 already up" "the output" \
    && expect_absent "$calls" "tool build" "the calls"; then
    pass
fi
run_cut "offline-countries publish refuses a code no area goes by beside one it has put up already" \
    "${publish_command[@]}" --only SI,ZZ
if expect_status 1 \
    && expect_contains "$output" 'no area goes by "ZZ";' "the error" \
    && expect_absent "$output" "every area is up" "the output"; then
    pass
fi

# The next option is not a value: taken as one, `--out --batch` would cut into
# a directory of that name.
for command_option in publish:--batch publish:--only publish:--planet publish:--extras publish:--margin-km \
    publish:--trails publish:--trails-margin-km trails:--out trails:--only trails:--trails trails:--trails-margin-km; do
    option="${command_option#*:}"
    run_cut "offline-countries ${command_option%%:*} needs a value with $option" \
        "$offline_countries" "${command_option%%:*}" "$option" --batch
    if expect_status 2 && expect_contains "$output" "Missing value for $option" "the error"; then
        if [[ -z "$calls" ]]; then pass; else fail "called something first" "$calls"; fi
    fi
done

for role_margin in trails:50 elevation:5 routing:5 places:15; do
    role="${role_margin%%:*}"
    run_cut "offline-countries $role cuts the listed areas at its own margin unless told another" \
        "$offline_countries" "$role" "--$role" "$publish_build/$role.pmtiles" --only AT --out "$cut_work/$role"
    if expect_status 0 \
        && expect_contains "$calls" "tool $role " "the calls" \
        && expect_contains "$calls" " --$role $publish_build/$role.pmtiles " "the cut" \
        && expect_contains "$calls" " --$role-margin-km ${role_margin#*:} " "the cut" \
        && expect_contains "$calls" " --$role-name $(plutil -extract "$role.0.name" raw -o - "$bundled_manifest") " "the cut" \
        && expect_contains "$calls" " --only AT " "the cut" \
        && expect_contains "$calls" " --out $cut_work/$role " "the cut"; then
        run_cut "offline-countries $role takes a margin of its own" \
            "$offline_countries" "$role" "--$role" "$publish_build/$role.pmtiles" "--$role-margin-km" 8.5
        if expect_status 0 && expect_contains "$calls" " --$role-margin-km 8.5 " "the cut"; then
            pass
        fi
    fi
    run_cut "offline-countries $role refuses the map's options" \
        "$offline_countries" "$role" --planet "$publish_build/planet.pmtiles"
    if expect_status 2 && expect_absent "$calls" "tool" "the calls"; then
        pass
    fi
done
rm "$stub_bin/swiftc" "$stub_bin/shasum"

stub_bucket

# Scripts/offline-countries.sh prune deletes the countries' archives of a
# build earlier than the one the server's manifest lists for their area, a
# region's and a detail file's included, and only those. An upload puts its
# files up before the manifest that lists them, so a later build's file the
# manifest does not list yet, and an area it does not list at all, are kept.
mkdir -p "$STUB_BUCKET/countries"
cat > "$STUB_BUCKET/countries/manifest.json" <<EOF
{"version": 1, "countries": [
 {"id": "SI", "build": "20261118", "schema": 4, "names": {},
  "bounds": {"west": 13.3, "south": 45.4, "east": 16.6, "north": 46.9},
  "outline": [[[13.3, 45.4], [16.6, 45.4], [16.6, 46.9], [13.3, 46.9], [13.3, 45.4]]],
  "files": [{"role": "basemap", "path": "countries/SI-20261118.pmtiles", "bytes": 7,
    "sha256": "$country_sha256", "minimumZoom": 0, "maximumZoom": 15}]},
 {"id": "US-CO", "group": "US", "build": "20261118", "schema": 4, "names": {"en": "Colorado"},
  "bounds": {"west": -109.1, "south": 37.0, "east": -102.0, "north": 41.0},
  "outline": [[[-109.1, 37.0], [-102.0, 37.0], [-102.0, 41.0], [-109.1, 41.0], [-109.1, 37.0]]],
  "files": [{"role": "basemap", "path": "countries/US-CO-20261118.pmtiles", "bytes": 7,
    "sha256": "$country_sha256", "minimumZoom": 0, "maximumZoom": 15}]}]}
EOF
for key in SI-20261117 SI-20261118 SI-detail-extras-20261117 SI-trails-20261117 SI-elevation-20261117 SI-routing-20261117 \
    SI-places-20261117 SI-20261119 US-CO-20261118 US-CO-detail-20261117 AT-20261118; do
    printf 'archive' > "$STUB_BUCKET/countries/$key.pmtiles"
done
run_script "offline-countries prune deletes only the countries' archives of builds the manifest has moved past" \
    "$offline_countries" prune
if expect_status 0 \
    && expect_contains "$output" "deleted countries/SI-20261117.pmtiles" "the output" \
    && expect_contains "$output" "deleted countries/US-CO-detail-20261117.pmtiles" "the output" \
    && expect_contains "$output" "deleted countries/SI-trails-20261117.pmtiles" "the output" \
    && expect_contains "$output" "deleted countries/SI-elevation-20261117.pmtiles" "the output" \
    && expect_contains "$output" "deleted countries/SI-routing-20261117.pmtiles" "the output" \
    && expect_contains "$output" "deleted countries/SI-places-20261117.pmtiles" "the output" \
    && expect_contains "$output" "kept countries/SI-20261119.pmtiles (7 bytes): no later build of its area is listed" \
        "the output" \
    && expect_contains "$output" "7 archives of builds the manifest has moved past, and 2 it does not list kept" \
        "the output"; then
    remaining="$(cd "$STUB_BUCKET/countries" && ls | LC_ALL=C sort | tr '\n' ' ')"
    if [[ "$remaining" != "AT-20261118.pmtiles SI-20261118.pmtiles SI-20261119.pmtiles US-CO-20261118.pmtiles manifest.json " ]]; then
        fail "the bucket holds the wrong countries afterwards" "$remaining"
    else
        pass
    fi
fi

rm "$STUB_BUCKET/countries/SI-20261118.pmtiles"
run_script "offline-countries prune deletes nothing while the manifest lists an archive the bucket lacks" \
    "$offline_countries" prune
if expect_status 1 \
    && expect_contains "$output" "lists countries/SI-20261118.pmtiles, which the bucket does not hold" "the error"; then
    pass
fi

# Only an upload goes on without a manifest on the server: it writes the first.
mv "$STUB_BUCKET/countries/manifest.json" "$bucket_work/countries-manifest.json"
run_script "offline-countries prune deletes nothing while the server has no manifest" \
    "$offline_countries" prune
mv "$bucket_work/countries-manifest.json" "$STUB_BUCKET/countries/manifest.json"
if expect_status 1 \
    && expect_contains "$output" "R2 answered 404 for countries/manifest.json" "the error" \
    && expect_absent "$calls" "DELETE" "the requests"; then
    pass
fi

# A file over what R2 takes in one request (Antarctica's heights are 5.7 GB)
# goes up in parts, naming its SHA-256 beside it as a single request does, and
# the manifest that lists it is written after it. The limit is a few bytes
# here, so a file of nine goes in parts.
mkdir -p "$countries_work/large"
printf 'elevation' > "$countries_work/large/SI-elevation-20261118.pmtiles"
large_sha256="$(shasum -a 256 "$countries_work/large/SI-elevation-20261118.pmtiles" | cut -d ' ' -f 1)"
cat > "$countries_work/large/manifest.json" <<EOF
{"version": 1, "countries": [{"id": "SI", "build": "20261118", "schema": 4, "names": {},
  "bounds": {"west": 13.3, "south": 45.4, "east": 16.6, "north": 46.9},
  "outline": [[[13.3, 45.4], [16.6, 45.4], [16.6, 46.9], [13.3, 46.9], [13.3, 45.4]]],
  "files": [{"role": "elevation", "path": "countries/SI-elevation-20261118.pmtiles", "bytes": 9,
    "sha256": "$large_sha256", "minimumZoom": 12, "maximumZoom": 12}]}]}
EOF
OPENHIKES_R2_LARGEST_PUT_BYTES=4 \
    run_script "offline-countries upload puts a file larger than one request takes up in parts, with its SHA-256" \
    "$offline_countries" upload "$countries_work/large"
if expect_status 0 \
    && expect_contains "$calls" "-X POST -H x-amz-meta-sha256: $large_sha256" "the requests" \
    && expect_contains "$calls" "?uploads" "the requests" \
    && expect_absent "$calls" "-T $countries_work/large/SI-elevation-20261118.pmtiles https" "the requests" \
    && expect_contains "$output" "uploaded countries/SI-elevation-20261118.pmtiles (9 bytes)" "the output" \
    && expect_contains "$output" "wrote countries/manifest.json" "the output" \
    && expect_contains "$(cat "$STUB_BUCKET/countries/SI-elevation-20261118.pmtiles")" "elevation" "the bucket" \
    && expect_contains "$(cat "$STUB_BUCKET/countries/manifest.json")" '"role":"elevation"' "the manifest" \
    && expect_contains "$(cat "$STUB_BUCKET/countries/manifest.json")" '"role":"basemap"' "the manifest"; then
    pass
fi
