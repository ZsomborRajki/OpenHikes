#!/usr/bin/env bash
#
# offline-countries.sh — cut the countries the app downloads out of the planet
# the OpenHikes map draws, and put them beside it on the tile server.
#
# An area is every country Natural Earth outlines, except the few too big for
# one download (Scripts/lib/offline-countries.json), which are cut by state or
# province instead (Scripts/lib/offline-countries/Areas.swift). Each is eight
# PMTiles archives, cut along its outline grown by a margin: the Protomaps
# basemap's tiles and the extras' (Scripts/vector-extras.sh) to zoom 14, which
# every download takes, and both at zoom 15, which the app's Extra Detail adds;
# the Community tab's day hikes, the squares of the trails archive
# (Scripts/trail-cells.sh) out to a much wider margin, which every download
# takes too (Scripts/lib/offline-countries/Trails.swift); and the heights, the
# squares of the elevation archive (Scripts/trail-cells.sh build-elevation)
# out to a few kilometres, which the app's Elevation Data takes
# (Scripts/lib/offline-countries/Elevation.swift); the trail graph, the
# regions of the routing archive (Scripts/trail-cells.sh build-routing) out
# to a few kilometres, which every download takes
# (Scripts/lib/offline-countries/Routing.swift); and the places, the squares
# of the places archive (Scripts/trail-cells.sh build-places) out to a place
# search's reach past the map, which every download takes too
# (Scripts/lib/offline-countries/Places.swift). They are read out of local
# copies of the archives the app's manifest names first, where
# Scripts/vector-archives.sh basemap, Scripts/vector-extras.sh build and
# Scripts/trail-cells.sh build-elevation leave them, or out of the R2 bucket
# `openhikes-tiles` with signed HTTP ranges where there is none, and each is
# read back through the app's own reader and held to the source before it is
# listed.
# `countries/manifest.json` lists them, with each file's size and SHA-256 and
# the outline the map draws; the app reads it from tiles.openhikes.app.
# *The offline countries* in AGENTS.md is what the app expects of them,
# *Refreshing the tile server* in OPERATIONS.md where this falls in a
# refresh, and OpenHikes/Tiles/Countries/OfflineCountryManifest.swift the
# format.
#
# It is a development tool and is in no gate, though its parts are:
# Scripts/run-script-tests.sh builds the tool and runs `selftest`.
#
# Usage:
#   Scripts/offline-countries.sh publish [--only AT,US] [--batch <n>] [--planet <file>]
#                                        [--extras <file>] [--margin-km <km>]
#                                        [--trails <file>] [--trails-margin-km <km>]
#                                        [--elevation <file>] [--elevation-margin-km <km>]
#                                        [--routing <file>] [--routing-margin-km <km>]
#                                        [--places <file>] [--places-margin-km <km>]
#   Scripts/offline-countries.sh build [--only AT,US] [--out <dir>] [--planet <file>]
#                                      [--extras <file>] [--margin-km <km>]
#                                      [--trails <file>] [--trails-margin-km <km>]
#                                      [--elevation <file>] [--elevation-margin-km <km>]
#                                      [--routing <file>] [--routing-margin-km <km>]
#                                      [--places <file>] [--places-margin-km <km>]
#   Scripts/offline-countries.sh trails [--only AT,US] [--out <dir>] [--trails <file>]
#                                       [--trails-margin-km <km>]
#   Scripts/offline-countries.sh elevation [--only AT,US] [--out <dir>] [--elevation <file>]
#                                          [--elevation-margin-km <km>]
#   Scripts/offline-countries.sh routing [--only AT,US] [--out <dir>] [--routing <file>]
#                                        [--routing-margin-km <km>]
#   Scripts/offline-countries.sh places [--only AT,US] [--out <dir>] [--places <file>]
#                                       [--places-margin-km <km>]
#   Scripts/offline-countries.sh upload <dir> [--dry-run]
#   Scripts/offline-countries.sh prune [--dry-run]
#   Scripts/offline-countries.sh areas
#   Scripts/offline-countries.sh inspect <file.pmtiles>...
#   Scripts/offline-countries.sh selftest
#
#   publish   Build and upload every area, or only those --only names, a batch
#             of --batch (20) at a time, deleting each batch once it is up, so
#             the disk holds no more than a batch beside the planet. It lists
#             the areas it has put up under .build/offline-countries, one list
#             for each basemap and extras, and a run after a stop goes on from
#             there, given the same files, margin and bucket as the run that
#             started the list, which it writes down beside it. Takes build's
#             options.
#   build     Cut every area, or only those --only names (a region's code, or a
#             split country's for all its regions), into <dir> (default
#             .build/offline-countries/out) with its manifest.json. The basemap
#             and the extras are the first the app's manifest names
#             (OpenHikes/Tiles/Vector/VectorTileArchiveManifest.json), read
#             from the local copies where there are whole ones, which is what
#             makes cutting the whole world take hours rather than a day, and
#             from the bucket where not; --planet and --extras name other
#             files. The build is named for the later of the two archives'
#             days. A 3 km margin by default. The day hikes are the first
#             trails archive the app's manifest names, read from the bucket
#             unless --trails names a copy, 50 km round the outline by
#             default. The heights are the first elevation archive it
#             names, read from the local copy build-elevation leaves under
#             ~/Library/Caches/OpenHikes/elevation where there is a whole
#             one and from the bucket where not, unless --elevation names
#             another, 5 km round the outline by default. The trail graph is
#             the first routing archive it names, read from the bucket
#             unless --routing names a copy (build-routing leaves one in its
#             --out), 5 km round the outline by default. The places are the
#             first places archive it names, read from the bucket unless
#             --places names a copy (pack leaves one), 15 km round the
#             outline by default.
#   trails    Cut the day hikes of every area the server's manifest lists, or
#             only those --only names, for the build it lists each at and
#             along the Natural Earth outline its map was cut along (the
#             list's own is simplified, and leaves out small islands), into
#             <dir> (default
#             .build/offline-countries/trails) with a manifest of those areas
#             with the file added: what brings the squares to a build already
#             up, which `upload <dir>` then puts beside it. Takes build's
#             --trails and --trails-margin-km.
#   elevation Cut the heights of the listed areas the same way, into <dir>
#             (default .build/offline-countries/elevation). Takes build's
#             --elevation and --elevation-margin-km.
#   routing   Cut the trail graph of the listed areas the same way, into
#             <dir> (default .build/offline-countries/routing). Takes build's
#             --routing and --routing-margin-km.
#   places    Cut the places of the listed areas the same way, into <dir>
#             (default .build/offline-countries/places). Takes build's
#             --places and --places-margin-km.
#   upload    Put <dir>'s files in the bucket under countries/, each with its
#             SHA-256 beside it, skipping any already there with the same bytes
#             and refusing one there with others, then merge its manifest into
#             the server's and write that last, so the app never lists a file
#             that is not there yet. A file the manifest lists that <dir> does
#             not hold has to be in the bucket already, with the same bytes.
#             A file the server lists for the same build in a role <dir>'s
#             manifest lacks stays listed: a role leaves an area's list only
#             with a new build. The server's tile route serves only the
#             names it knows (~/Documents/OpenHikesTiles/worker.js), so a
#             file of a new role needs the route first.
#   prune     Delete every archive under countries/ of a build earlier than
#             the one the server's manifest lists for its area, keeping any
#             other the manifest does not list, since an upload puts its files
#             up before the manifest. An app that already has the manifest
#             that listed one and asks for it fails that download, and tries
#             again from the manifest it reads next.
#   areas     Print every area build cuts, its code and a region's country.
#   inspect   Print an archive's header.
#   selftest  Cut a made-up archive and read it back.
#
# Environment:
#   OPENHIKES_R2_ENV  The bucket's S3 keys (default
#                     ~/.config/openhikes/r2-openhikes-tiles.env: R2_ACCOUNT_ID,
#                     R2_ACCESS_KEY_ID, R2_SECRET_ACCESS_KEY, R2_BUCKET), as for
#                     Scripts/vector-extras.sh (Scripts/lib/r2.sh).
#   OPENHIKES_OFFLINE_COUNTRIES_BUILD  Where the tool is compiled to.
#   OPENHIKES_ELEVATION_CACHE  Where build-elevation left the world's heights
#                     (default ~/Library/Caches/OpenHikes/elevation/world).
#   OPENHIKES_R2_LARGEST_PUT_BYTES  The most bytes `upload` sends in one
#                     request (default 5 GiB, R2's limit); a larger file goes
#                     in parts.
#
set -euo pipefail

repository_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
build_dir="${OPENHIKES_OFFLINE_COUNTRIES_BUILD:-$repository_root/.build/offline-countries}"
tool="$build_dir/offline-countries"
cache="$HOME/Library/Caches/OpenHikes/offline-countries"
# Where Scripts/vector-archives.sh basemap and Scripts/vector-extras.sh build
# leave their archives.
archives_cache="${OPENHIKES_VECTOR_ARCHIVES_CACHE:-$HOME/Library/Caches/OpenHikes/vector-archives}"
extras_cache="${OPENHIKES_VECTOR_EXTRAS_CACHE:-$HOME/Library/Caches/OpenHikes/vector-extras}"
# Where Scripts/trail-cells.sh build-elevation is pointed for the world's
# heights (its --out).
elevation_cache="${OPENHIKES_ELEVATION_CACHE:-$HOME/Library/Caches/OpenHikes/elevation/world}"
largest_put="${OPENHIKES_R2_LARGEST_PUT_BYTES:-$(( 5 * 1024 * 1024 * 1024 ))}"

# shellcheck source=lib/r2.sh
source "$repository_root/Scripts/lib/r2.sh"
# shellcheck source=lib/args.sh
source "$repository_root/Scripts/lib/args.sh"
# shellcheck source=lib/swift-tool.sh
source "$repository_root/Scripts/lib/swift-tool.sh"
die_prefix="offline-countries"

# Natural Earth's 1:50m countries and 1:10m states and provinces, public
# domain, pinned to a release.
natural_earth="https://raw.githubusercontent.com/nvkelso/natural-earth-vector/v5.1.2/geojson"
outlines_url="$natural_earth/ne_50m_admin_0_countries.geojson"
outlines_sha256="3e458fc036ad0a66411f2c1e6cac49c5d7bfb81cb1123bc513b22511a2b7fdeb"
regions_url="$natural_earth/ne_10m_admin_1_states_provinces.geojson"
regions_sha256="22d0e3ad85eb3e27f17cabf8ba2d50e554fbc27a87796ff891d958185da62fb5"

usage() {
    sed -n '/^# Usage:/,/^# Environment:/p' "${BASH_SOURCE[0]}" | sed '$d' | sed 's/^# \{0,1\}//' >&2
    exit 2
}

# The app's files the tool is compiled with: the format, the reader, the
# manifest and the digest its files are checked by, as they stand, which is
# why each imports nothing of the app's; and the squares' grids and where
# each is in its archive, for the day hikes, the heights, the trail graph
# and the places, with the files they name (SquareArchive.swift names all
# five sets).
tool_sources() {
    printf '%s\n' "$repository_root"/Scripts/lib/offline-countries/*.swift \
        "$repository_root/OpenHikes/General/PackedBytes.swift" \
        "$repository_root/OpenHikes/Tiles/Countries/PMTilesFile.swift" \
        "$repository_root/OpenHikes/Tiles/Countries/PMTilesArchive.swift" \
        "$repository_root/OpenHikes/Tiles/Countries/OfflineCountryManifest.swift" \
        "$repository_root/OpenHikes/Tiles/Countries/OfflineCountryDigest.swift" \
        "$repository_root/OpenHikes/Tiles/Squares/SquareArchive.swift" \
        "$repository_root/OpenHikes/Tiles/Squares/DegreeGrid.swift" \
        "$repository_root/OpenHikes/Community/Curated/Cells/TrailCellGrid.swift" \
        "$repository_root/OpenHikes/Community/Curated/Cells/TrailCellFile.swift" \
        "$repository_root/OpenHikes/Tiles/HikingRoutes/RouteSquareGrid.swift" \
        "$repository_root/OpenHikes/Hikes/Places/Squares/PlaceSquareGrid.swift" \
        "$repository_root/OpenHikes/Hikes/Places/Squares/PlaceSquareFile.swift" \
        "$repository_root/OpenHikes/Hikes/Elevation/ElevationSquareGrid.swift" \
        "$repository_root/OpenHikes/Hikes/Elevation/ElevationSquareFile.swift" \
        "$repository_root/OpenHikes/Recording/Squares/RoutingGraphArchive.swift" \
        "$repository_root/OpenHikes/Recording/Squares/TrailGraphSquareGrid.swift" \
        "$repository_root/OpenHikes/Recording/Squares/TrailGraphSquareFile.swift" \
        "$repository_root/OpenHikes/Recording/TrailGraphHighway.swift"
}

# How prepare_tool (Scripts/lib/swift-tool.sh) compiles the tool.
tool_flags=(-O -swift-version 6 -warnings-as-errors -parse-as-library)

# The first of `list` (basemaps, extras, trails, elevation, routing or places) the app's manifest names,
# which is what the app draws or reads from, read out of the app rather than
# spelled here.
archive_name() {
    local list="$1" manifest="$repository_root/OpenHikes/Tiles/Vector/VectorTileArchiveManifest.json" name
    name="$(plutil -extract "$list.0.name" raw -o - "$manifest" 2>/dev/null)" \
        || die "could not read the first of $list out of $manifest"
    printf '%s\n' "$name"
}

# The generation of the first extras the app's manifest names, which an area
# cut from them carries, so that a build which draws only earlier ones leaves
# it off its list.
extras_generation() {
    local manifest="$repository_root/OpenHikes/Tiles/Vector/VectorTileArchiveManifest.json" generation
    generation="$(plutil -extract "extras.0.generation" raw -o - "$manifest" 2>/dev/null)" \
        || die "could not read the first extras' generation out of $manifest"
    [[ "$generation" =~ ^[1-9][0-9]*$ ]] || die "the first extras' generation in $manifest is '$generation'"
    printf '%s\n' "$generation"
}

# The archive to cut from: a local copy where there is a whole one, as large
# as the bucket's, and the bucket's where there is none. A copy of another
# size is a download or a build cut short, which nothing should be cut from.
archive_source() {
    local name="$1" directory size remote
    for directory in "$archives_cache" "$extras_cache" "$elevation_cache"; do
        [[ -f "$directory/$name.pmtiles" ]] || continue
        size="$(stat -f %z "$directory/$name.pmtiles")"
        remote="$(r2_list "$name.pmtiles" / | awk -F '\t' -v key="$name.pmtiles" '$1 == key { print $2 }')"
        [[ "$size" == "$remote" ]] \
            || die "$directory/$name.pmtiles is $size bytes and the bucket's ${remote:-is missing}; delete it, or name the file to cut from"
        printf '%s\n' "$directory/$name.pmtiles"
        return
    done
    printf 'r2:%s.pmtiles\n' "$name"
}

# A Natural Earth file, downloaded once and held to its pinned SHA-256.
natural_earth_file() {
    local url="$1" sha256="$2" file
    file="$cache/$(basename "$url" .geojson)-5.1.2.geojson"
    if [[ ! -f "$file" ]]; then
        mkdir -p "$cache"
        curl -sSfL -o "$file.part" "$url" || die "could not download $url"
        mv "$file.part" "$file"
    fi
    [[ "$(shasum -a 256 "$file" | cut -d ' ' -f 1)" == "$sha256" ]] \
        || die "$file is not the pinned Natural Earth release; delete it and build again"
    printf '%s\n' "$file"
}

build() {
    local out="$repository_root/.build/offline-countries/out" planet_file="" extras="" only="" margin=3
    local trails_file="" trails_margin=50 elevation_file="" elevation_margin=5 routing_file="" routing_margin=5
    local places_file="" places_margin=15
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --out) out="$2"; shift 2 ;;
            --planet) planet_file="$2"; shift 2 ;;
            --extras) extras="$2"; shift 2 ;;
            --only) only="$2"; shift 2 ;;
            --margin-km) margin="$2"; shift 2 ;;
            --trails) trails_file="$2"; shift 2 ;;
            --trails-margin-km) trails_margin="$2"; shift 2 ;;
            --elevation) elevation_file="$2"; shift 2 ;;
            --elevation-margin-km) elevation_margin="$2"; shift 2 ;;
            --routing) routing_file="$2"; shift 2 ;;
            --routing-margin-km) routing_margin="$2"; shift 2 ;;
            --places) places_file="$2"; shift 2 ;;
            --places-margin-km) places_margin="$2"; shift 2 ;;
            *) usage ;;
        esac
    done
    local basemap planet extras_name extras_day build
    basemap="$(archive_name basemaps)"
    planet="${basemap#planet-}"
    [[ "$planet" =~ ^[0-9]{8}$ ]] || die "the basemap $basemap is not named planet-YYYYMMDD"
    extras_name="$(archive_name extras)"
    [[ "$extras_name" =~ ^extras-([0-9]{8})(-[0-9]{2})?$ ]] \
        || die "the extras $extras_name are not named extras-YYYYMMDD-HH"
    extras_day="${BASH_REMATCH[1]}"
    # A build is named for the later of its two archives' days, so a cut
    # over new extras on the same basemap goes up under names of its own,
    # and an installed app, which offers a later build as an update, offers
    # it. A second cut on one day over the same two days is refused at the
    # upload, which keeps a name's bytes, and waits for a newer archive.
    build="$planet"
    [[ "$extras_day" < "$build" ]] || build="$extras_day"
    local outline_file region_file
    outline_file="$(natural_earth_file "$outlines_url" "$outlines_sha256")"
    region_file="$(natural_earth_file "$regions_url" "$regions_sha256")"
    r2_load_keys
    [[ -n "$planet_file" ]] || planet_file="$(archive_source "$basemap")"
    [[ -n "$extras" ]] || extras="$(archive_source "$extras_name")"
    local trails_name elevation_name routing_name places_name
    trails_name="$(archive_name trails)"
    [[ -n "$trails_file" ]] || trails_file="$(archive_source "$trails_name")"
    elevation_name="$(archive_name elevation)"
    [[ -n "$elevation_file" ]] || elevation_file="$(archive_source "$elevation_name")"
    routing_name="$(archive_name routing)"
    [[ -n "$routing_file" ]] || routing_file="$(archive_source "$routing_name")"
    places_name="$(archive_name places)"
    [[ -n "$places_file" ]] || places_file="$(archive_source "$places_name")"
    # The manifest's first extras are of the generation it gives them,
    # whether they were found here or named, as `publish` names them, and an
    # archive's name is never given to another build. Any other extras are
    # of no generation this knows.
    local generation="" extras_file_name="${extras#r2:}"
    if [[ "${extras_file_name##*/}" == "$extras_name.pmtiles" ]]; then
        generation="$(extras_generation)"
    fi
    echo "offline-countries: cutting build $build from $planet_file, $extras, $trails_file, $elevation_file, $routing_file and $places_file"
    prepare_tool "$tool" "${tool_flags[@]}"
    local arguments=(build --planet "$planet_file" --extras "$extras" --build "$build"
        --outlines "$outline_file" --regions "$region_file"
        --countries "$repository_root/Scripts/lib/offline-countries.json"
        --out "$out" --margin-km "$margin"
        --trails "$trails_file" --trails-name "$trails_name" --trails-margin-km "$trails_margin"
        --elevation "$elevation_file" --elevation-name "$elevation_name"
        --elevation-margin-km "$elevation_margin"
        --routing "$routing_file" --routing-name "$routing_name" --routing-margin-km "$routing_margin"
        --places "$places_file" --places-name "$places_name" --places-margin-km "$places_margin"
        --server "https://tiles.openhikes.app/$basemap")
    [[ -z "$only" ]] || arguments+=(--only "$only")
    [[ -z "$generation" ]] || arguments+=(--extras-generation "$generation")
    "$tool" "${arguments[@]}"
    echo "offline-countries: built into $out"
}

upload() {
    [[ $# -ge 1 ]] || usage
    # How often a HEAD is asked again when it times out or R2 answers a
    # server error: under `pipefail` one that fails ends the whole upload,
    # which a single timeout did 36 areas into a resumed run of 381.
    local head_retries=(--retry 4 --retry-delay "${OPENHIKES_R2_RETRY_SECONDS:-2}")
    local dir="$1" dry_run=false
    shift
    [[ "${1:-}" != "--dry-run" ]] || dry_run=true
    [[ -f "$dir/manifest.json" ]] || die "no manifest.json in $dir"
    r2_load_keys
    prepare_tool "$tool" "${tool_flags[@]}"
    local base listing
    base="$(r2_url)"
    listing="$("$tool" files "$dir/manifest.json")" || die "could not read $dir/manifest.json"
    [[ -n "$listing" ]] || die "$dir/manifest.json lists no files"
    local path bytes sha256 name local_size head status remote_size remote_sha256
    while IFS=$'\t' read -r path bytes sha256; do
        name="$(basename "$path")"
        if [[ ! -f "$dir/$name" ]]; then
            # A file of the build that is up already, beside one this cut
            # adds to it (`trails`, `elevation`, `routing`, `places`): the manifest goes on
            # promising it, so it has to be the bucket's, byte for byte.
            head="$(r2_curl "${head_retries[@]}" -I "$base/$path" | tr -d '\r')"
            status="$(printf '%s\n' "$head" | head -n 1 | awk '{print $2}')"
            [[ "$status" == 200 ]] || die "the manifest lists $name, which is neither in $dir nor in the bucket"
            remote_size="$(printf '%s\n' "$head" | awk 'tolower($1) == "content-length:" {print $2}')"
            remote_sha256="$(printf '%s\n' "$head" | awk 'tolower($1) == "x-amz-meta-sha256:" {print $2}')"
            [[ "$remote_size" == "$bytes" && "$remote_sha256" == "$sha256" ]] \
                || die "$path is in the bucket, and not as the manifest describes it"
            echo "offline-countries: $path is already there"
            continue
        fi
        local_size="$(stat -f %z "$dir/$name")"
        [[ "$local_size" == "$bytes" ]] || die "$name is $local_size bytes, and the manifest says $bytes"
        [[ "$(shasum -a 256 "$dir/$name" | cut -d ' ' -f 1)" == "$sha256" ]] \
            || die "$name is not the file the manifest describes"
        head="$(r2_curl "${head_retries[@]}" -I "$base/$path" | tr -d '\r')"
        status="$(printf '%s\n' "$head" | head -n 1 | awk '{print $2}')"
        case "$status" in
            404) ;;
            200)
                # The manifest is about to promise the app these bytes, and an
                # app throws away a download whose SHA-256 is not the one
                # promised, so a name already taken is reused only for the same
                # bytes. An upload from here names its digest beside the
                # object; one put there without it is read back to be sure.
                remote_size="$(printf '%s\n' "$head" | awk 'tolower($1) == "content-length:" {print $2}')"
                [[ "$remote_size" == "$local_size" ]] \
                    || die "$path is in the bucket at $remote_size bytes; a build goes under a new date"
                remote_sha256="$(printf '%s\n' "$head" | awk 'tolower($1) == "x-amz-meta-sha256:" {print $2}')"
                if [[ -z "$remote_sha256" ]]; then
                    remote_sha256="$(r2_curl -f "$base/$path" | shasum -a 256 | cut -d ' ' -f 1)" \
                        || die "could not read $path back from the bucket"
                fi
                [[ "$remote_sha256" == "$sha256" ]] \
                    || die "$path is in the bucket with other bytes; a build goes under a new date"
                echo "offline-countries: $path is already there"
                continue
                ;;
            *) die "R2 answered $status when asked for $path" ;;
        esac
        if [[ "$dry_run" == true ]]; then
            echo "offline-countries: would upload $path ($local_size bytes)"
            continue
        fi
        if (( local_size > largest_put )); then
            # Over the 5 GiB R2 takes in one request (Antarctica's heights):
            # in parts, which completes only on a free key and is held to
            # the parts' MD5s as it lands.
            r2_put_parts "$dir/$name" "$path" 256 "" "$sha256" || die "could not upload $path"
            echo "offline-countries: uploaded $path ($local_size bytes)"
            continue
        fi
        status="$(r2_put -H "If-None-Match: *" \
            -H "Content-Type: application/octet-stream" -H "x-amz-meta-sha256: $sha256" \
            -T "$dir/$name" "$base/$path")"
        if [[ "$status" == 412 ]]; then
            # Taken since the HEAD above: by an attempt of ours that landed
            # after all, if the digest beside it is this file's.
            remote_sha256="$(r2_curl "${head_retries[@]}" -I "$base/$path" | tr -d '\r' \
                | awk 'tolower($1) == "x-amz-meta-sha256:" {print $2}')"
            [[ "$remote_sha256" == "$sha256" ]] || die "$path reached the bucket from another upload first"
            status=200
        fi
        [[ "$status" == 200 ]] || die "R2 answered $status to the upload of $path"
        echo "offline-countries: uploaded $path ($local_size bytes)"
    done <<< "$listing"

    local server_manifest="$dir/.server-manifest.json" merged="$dir/.merged-manifest.json"
    status="$(r2_curl -o "$server_manifest" -w "%{http_code}" "$base/countries/manifest.json")"
    case "$status" in
        200) ;;
        404) rm -f "$server_manifest" ;;
        *) die "R2 answered $status when asked for the manifest" ;;
    esac
    "$tool" merge --server "$server_manifest" --build "$dir/manifest.json" --out "$merged"
    if [[ "$dry_run" == true ]]; then
        echo "offline-countries: would write the merged manifest ($merged)"
        return
    fi
    status="$(r2_put -H "Content-Type: application/json" -T "$merged" "$base/countries/manifest.json")"
    [[ "$status" == 200 ]] || die "R2 answered $status to the manifest"
    echo "offline-countries: wrote countries/manifest.json"
}

# What a cut reads an archive from, as `publish` records it: a file and its
# size, or the bucket's key.
source_identity() {
    if [[ -f "$1" ]]; then
        printf '%s, %s bytes\n' "$1" "$(stat -f %z "$1")"
    else
        printf '%s\n' "$1"
    fi
}

# `publish`: build and upload a batch at a time, as Usage says.
publish() {
    local only="" batch_size=20 planet_file="" extras_file="" margin=3 trails_file="" trails_margin=50
    local elevation_file="" elevation_margin=5 routing_file="" routing_margin=5 places_file="" places_margin=15
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --only) only="$2"; shift 2 ;;
            --batch) batch_size="$2"; shift 2 ;;
            --planet) planet_file="$2"; shift 2 ;;
            --extras) extras_file="$2"; shift 2 ;;
            --margin-km) margin="$2"; shift 2 ;;
            --trails) trails_file="$2"; shift 2 ;;
            --trails-margin-km) trails_margin="$2"; shift 2 ;;
            --elevation) elevation_file="$2"; shift 2 ;;
            --elevation-margin-km) elevation_margin="$2"; shift 2 ;;
            --routing) routing_file="$2"; shift 2 ;;
            --routing-margin-km) routing_margin="$2"; shift 2 ;;
            --places) places_file="$2"; shift 2 ;;
            --places-margin-km) places_margin="$2"; shift 2 ;;
            *) usage ;;
        esac
    done
    [[ "$batch_size" =~ ^[1-9][0-9]*$ ]] || usage
    local basemap extras trails elevation routing places work
    basemap="$(archive_name basemaps)"
    extras="$(archive_name extras)"
    trails="$(archive_name trails)"
    elevation="$(archive_name elevation)"
    routing="$(archive_name routing)"
    places="$(archive_name places)"
    work="$build_dir/publish-$basemap-$extras"
    # The areas listed done are one build, so every batch of it is cut from
    # the same six files along the same margins and goes to the same
    # bucket. The first run of a list writes down what it was given, and a
    # run given anything else is refused rather than mixed into the build.
    r2_load_keys
    [[ -n "$planet_file" ]] || planet_file="$(archive_source "$basemap")"
    [[ -n "$extras_file" ]] || extras_file="$(archive_source "$extras")"
    [[ -n "$trails_file" ]] || trails_file="$(archive_source "$trails")"
    [[ -n "$elevation_file" ]] || elevation_file="$(archive_source "$elevation")"
    [[ -n "$routing_file" ]] || routing_file="$(archive_source "$routing")"
    [[ -n "$places_file" ]] || places_file="$(archive_source "$places")"
    local settings
    settings="$(printf 'planet %s\nextras %s\nmargin %s km\ntrails %s\ntrails margin %s km\nelevation %s\nelevation margin %s km\nrouting %s\nrouting margin %s km\nplaces %s\nplaces margin %s km\nbucket %s/%s' \
        "$(source_identity "$planet_file")" "$(source_identity "$extras_file")" "$margin" \
        "$(source_identity "$trails_file")" "$trails_margin" \
        "$(source_identity "$elevation_file")" "$elevation_margin" \
        "$(source_identity "$routing_file")" "$routing_margin" \
        "$(source_identity "$places_file")" "$places_margin" \
        "$R2_ACCOUNT_ID" "$R2_BUCKET")"
    mkdir -p "$work"
    touch "$work/done.txt"
    if [[ ! -s "$work/done.txt" ]]; then
        printf '%s\n' "$settings" > "$work/settings.txt"
    elif [[ "$(cat "$work/settings.txt" 2>/dev/null)" != "$settings" ]]; then
        die "$work lists areas put up with other settings than these:
$settings
Go on with the ones it was started with, or delete it to start over:
$(cat "$work/settings.txt" 2>/dev/null || echo "(none recorded)")"
    fi
    # The list is read whole before it is used, so a tool that fails to
    # build or to read the outlines stops the run rather than reading as no
    # areas left to publish.
    local area_list id group wanted=",$only," remaining=()
    area_list="$(areas)" || die "could not list the areas; nothing was published"
    [[ -n "$area_list" ]] || die "the tool listed no areas; nothing was published"
    while IFS=$'\t' read -r id group; do
        [[ -z "$only" || "$wanted" == *",$id,"* || ( -n "$group" && "$wanted" == *",$group,"* ) ]] || continue
        grep -qx "$id" "$work/done.txt" || remaining+=("$id")
    done <<< "$area_list"
    echo "offline-countries: ${#remaining[@]} areas to publish, $(wc -l < "$work/done.txt" | tr -d ' ') already up"
    local start batch
    for (( start = 0; start < ${#remaining[@]}; start += batch_size )); do
        batch=("${remaining[@]:start:batch_size}")
        rm -rf "$work/batch"
        build --only "$(IFS=,; echo "${batch[*]}")" --out "$work/batch" \
            --planet "$planet_file" --extras "$extras_file" --margin-km "$margin" \
            --trails "$trails_file" --trails-margin-km "$trails_margin" \
            --elevation "$elevation_file" --elevation-margin-km "$elevation_margin" \
            --routing "$routing_file" --routing-margin-km "$routing_margin" \
            --places "$places_file" --places-margin-km "$places_margin"
        upload "$work/batch"
        printf '%s\n' "${batch[@]}" >> "$work/done.txt"
        rm -rf "$work/batch"
        echo "offline-countries: $(( start + ${#batch[@]} )) of ${#remaining[@]} published"
    done
    echo "offline-countries: every area is up; Scripts/offline-countries.sh prune deletes the older builds' files"
}

# `prune [--dry-run]`: the files of builds the server's manifest has moved
# past, deleted.
prune() {
    local dry_run=false
    [[ $# -eq 0 ]] || { [[ $# -eq 1 && "$1" == --dry-run ]] || usage; dry_run=true; }
    r2_load_keys
    prepare_tool "$tool" "${tool_flags[@]}"
    mkdir -p "$build_dir"
    local manifest="$build_dir/.server-manifest.json" status
    status="$(r2_curl -o "$manifest" -w "%{http_code}" "$(r2_url countries/manifest.json)")"
    [[ "$status" == 200 ]] || die "R2 answered $status for countries/manifest.json; prune nothing without it"
    local listed objects keys path
    listed="$("$tool" files "$manifest" | cut -f 1)"
    [[ -n "$listed" ]] || die "countries/manifest.json lists no files; prune nothing without them"
    objects="$(r2_list countries/)"
    keys="$(cut -f 1 <<< "$objects")"
    while IFS= read -r path; do
        grep -qxF "$path" <<< "$keys" \
            || die "the manifest lists $path, which the bucket does not hold; prune nothing until it does"
    done <<< "$listed"
    # An upload puts an area's files in the bucket before the manifest that
    # lists them, so a file the manifest does not list may be on its way into
    # it. Only one of a build earlier than the one listed for its area goes:
    # an area's listed build only rises (`merge` refuses an earlier one), so
    # nothing lists that file again. A file of the listed build or a later
    # one, of an area not listed at all, or of a name no build gives is kept.
    # A file's area and build are read off its name,
    # `countries/<area>[-detail][-extras]-<build>.pmtiles`,
    # `countries/<area>-trails-<build>.pmtiles`,
    # `countries/<area>-elevation-<build>.pmtiles`,
    # `countries/<area>-routing-<build>.pmtiles` or
    # `countries/<area>-places-<build>.pmtiles`.
    local verdicts
    verdicts="$({ awk '{ print "listed\t" $0 }' <<< "$listed"; awk '{ print "object\t" $0 }' <<< "$objects"; } \
        | awk -F '\t' '
        function area_build(key,    stem, parts, count, i) {
            if (key !~ /^countries\/[^\/]+\.pmtiles$/) return 0
            stem = substr(key, 11, length(key) - 18)
            count = split(stem, parts, "-")
            if (count < 2 || parts[count] !~ /^[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]$/) return 0
            build = parts[count--]
            if (count > 1 && (parts[count] == "trails" || parts[count] == "elevation" || parts[count] == "routing" ||
                parts[count] == "places")) count--
            if (count > 1 && parts[count] == "extras") count--
            if (count > 1 && parts[count] == "detail") count--
            area = parts[1]
            for (i = 2; i <= count; i++) area = area "-" parts[i]
            return 1
        }
        $1 == "listed" { isListed[$2] = 1; if (area_build($2)) listedBuild[area] = build; next }
        $2 !~ /\.pmtiles$/ || ($2 in isListed) { next }
        area_build($2) && (area in listedBuild) && build < listedBuild[area] { print "retired\t" $2 "\t" $3; next }
        { print "kept\t" $2 "\t" $3 }
    ')"
    local verdict key bytes doomed=0 spared=0
    while IFS=$'\t' read -r verdict key bytes; do
        case "$verdict" in
            retired)
                doomed=$(( doomed + 1 ))
                if [[ "$dry_run" == true ]]; then
                    echo "offline-countries: would delete $key ($bytes bytes)"
                else
                    r2_delete "$key"
                    echo "offline-countries: deleted $key ($bytes bytes)"
                fi
                ;;
            kept)
                spared=$(( spared + 1 ))
                echo "offline-countries: kept $key ($bytes bytes): no later build of its area is listed"
                ;;
        esac
    done <<< "$verdicts"
    echo "offline-countries: $doomed archives of builds the manifest has moved past$([[ "$dry_run" == true ]] \
        && echo ", none deleted"), and $spared it does not list kept"
}

# `trails`: the day hikes of the areas the server lists, for the builds it
# lists them at, as Usage says.
trails() {
    local out="$repository_root/.build/offline-countries/trails" only="" trails_file="" trails_margin=50
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --out) out="$2"; shift 2 ;;
            --only) only="$2"; shift 2 ;;
            --trails) trails_file="$2"; shift 2 ;;
            --trails-margin-km) trails_margin="$2"; shift 2 ;;
            *) usage ;;
        esac
    done
    r2_load_keys
    prepare_tool "$tool" "${tool_flags[@]}"
    local trails_name status manifest="$build_dir/.server-manifest.json"
    trails_name="$(archive_name trails)"
    [[ -n "$trails_file" ]] || trails_file="$(archive_source "$trails_name")"
    mkdir -p "$build_dir"
    status="$(r2_curl -o "$manifest" -w "%{http_code}" "$(r2_url countries/manifest.json)")"
    [[ "$status" == 200 ]] || die "R2 answered $status for countries/manifest.json"
    echo "offline-countries: cutting the day hikes of the listed areas from $trails_file"
    # The outlines the map was cut along, which the file is cut along too.
    local outline_file region_file
    outline_file="$(natural_earth_file "$outlines_url" "$outlines_sha256")"
    region_file="$(natural_earth_file "$regions_url" "$regions_sha256")"
    local arguments=(trails --manifest "$manifest" --trails "$trails_file" --trails-name "$trails_name"
        --trails-margin-km "$trails_margin" --out "$out" --server "https://tiles.openhikes.app"
        --countries "$repository_root/Scripts/lib/offline-countries.json"
        --outlines "$outline_file" --regions "$region_file")
    [[ -z "$only" ]] || arguments+=(--only "$only")
    "$tool" "${arguments[@]}"
    echo "offline-countries: built into $out; Scripts/offline-countries.sh upload $out puts them up"
}

# `elevation`: the heights of the areas the server lists, for the builds it
# lists them at, as Usage says.
elevation() {
    local out="$repository_root/.build/offline-countries/elevation" only="" elevation_file="" elevation_margin=5
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --out) out="$2"; shift 2 ;;
            --only) only="$2"; shift 2 ;;
            --elevation) elevation_file="$2"; shift 2 ;;
            --elevation-margin-km) elevation_margin="$2"; shift 2 ;;
            *) usage ;;
        esac
    done
    r2_load_keys
    prepare_tool "$tool" "${tool_flags[@]}"
    local elevation_name status manifest="$build_dir/.server-manifest.json"
    elevation_name="$(archive_name elevation)"
    [[ -n "$elevation_file" ]] || elevation_file="$(archive_source "$elevation_name")"
    mkdir -p "$build_dir"
    status="$(r2_curl -o "$manifest" -w "%{http_code}" "$(r2_url countries/manifest.json)")"
    [[ "$status" == 200 ]] || die "R2 answered $status for countries/manifest.json"
    echo "offline-countries: cutting the heights of the listed areas from $elevation_file"
    # The outlines the map was cut along, which the file is cut along too.
    local outline_file region_file
    outline_file="$(natural_earth_file "$outlines_url" "$outlines_sha256")"
    region_file="$(natural_earth_file "$regions_url" "$regions_sha256")"
    local arguments=(elevation --manifest "$manifest" --elevation "$elevation_file"
        --elevation-name "$elevation_name" --elevation-margin-km "$elevation_margin"
        --out "$out" --server "https://tiles.openhikes.app"
        --countries "$repository_root/Scripts/lib/offline-countries.json"
        --outlines "$outline_file" --regions "$region_file")
    [[ -z "$only" ]] || arguments+=(--only "$only")
    "$tool" "${arguments[@]}"
    echo "offline-countries: built into $out; Scripts/offline-countries.sh upload $out puts them up"
}

# `routing`: the trail graph of the areas the server lists, for the builds it
# lists them at, as Usage says.
routing() {
    local out="$repository_root/.build/offline-countries/routing" only="" routing_file="" routing_margin=5
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --out) out="$2"; shift 2 ;;
            --only) only="$2"; shift 2 ;;
            --routing) routing_file="$2"; shift 2 ;;
            --routing-margin-km) routing_margin="$2"; shift 2 ;;
            *) usage ;;
        esac
    done
    r2_load_keys
    prepare_tool "$tool" "${tool_flags[@]}"
    local routing_name status manifest="$build_dir/.server-manifest.json"
    routing_name="$(archive_name routing)"
    [[ -n "$routing_file" ]] || routing_file="$(archive_source "$routing_name")"
    mkdir -p "$build_dir"
    status="$(r2_curl -o "$manifest" -w "%{http_code}" "$(r2_url countries/manifest.json)")"
    [[ "$status" == 200 ]] || die "R2 answered $status for countries/manifest.json"
    echo "offline-countries: cutting the trail graph of the listed areas from $routing_file"
    # The outlines the map was cut along, which the file is cut along too.
    local outline_file region_file
    outline_file="$(natural_earth_file "$outlines_url" "$outlines_sha256")"
    region_file="$(natural_earth_file "$regions_url" "$regions_sha256")"
    local arguments=(routing --manifest "$manifest" --routing "$routing_file"
        --routing-name "$routing_name" --routing-margin-km "$routing_margin"
        --out "$out" --server "https://tiles.openhikes.app"
        --countries "$repository_root/Scripts/lib/offline-countries.json"
        --outlines "$outline_file" --regions "$region_file")
    [[ -z "$only" ]] || arguments+=(--only "$only")
    "$tool" "${arguments[@]}"
    echo "offline-countries: built into $out; Scripts/offline-countries.sh upload $out puts them up"
}

# `places`: the places of the areas the server lists, for the builds it lists
# them at, as Usage says.
places() {
    local out="$repository_root/.build/offline-countries/places" only="" places_file="" places_margin=15
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --out) out="$2"; shift 2 ;;
            --only) only="$2"; shift 2 ;;
            --places) places_file="$2"; shift 2 ;;
            --places-margin-km) places_margin="$2"; shift 2 ;;
            *) usage ;;
        esac
    done
    r2_load_keys
    prepare_tool "$tool" "${tool_flags[@]}"
    local places_name status manifest="$build_dir/.server-manifest.json"
    places_name="$(archive_name places)"
    [[ -n "$places_file" ]] || places_file="$(archive_source "$places_name")"
    mkdir -p "$build_dir"
    status="$(r2_curl -o "$manifest" -w "%{http_code}" "$(r2_url countries/manifest.json)")"
    [[ "$status" == 200 ]] || die "R2 answered $status for countries/manifest.json"
    echo "offline-countries: cutting the places of the listed areas from $places_file"
    # The outlines the map was cut along, which the file is cut along too.
    local outline_file region_file
    outline_file="$(natural_earth_file "$outlines_url" "$outlines_sha256")"
    region_file="$(natural_earth_file "$regions_url" "$regions_sha256")"
    local arguments=(places --manifest "$manifest" --places "$places_file"
        --places-name "$places_name" --places-margin-km "$places_margin"
        --out "$out" --server "https://tiles.openhikes.app"
        --countries "$repository_root/Scripts/lib/offline-countries.json"
        --outlines "$outline_file" --regions "$region_file")
    [[ -z "$only" ]] || arguments+=(--only "$only")
    "$tool" "${arguments[@]}"
    echo "offline-countries: built into $out; Scripts/offline-countries.sh upload $out puts them up"
}

areas() {
    prepare_tool "$tool" "${tool_flags[@]}"
    "$tool" areas --countries "$repository_root/Scripts/lib/offline-countries.json" \
        --outlines "$(natural_earth_file "$outlines_url" "$outlines_sha256")" \
        --regions "$(natural_earth_file "$regions_url" "$regions_sha256")"
}

[[ $# -ge 1 ]] || usage
command="$1"
shift
case "$command" in
    publish) publish "$@" ;;
    build) build "$@" ;;
    trails) trails "$@" ;;
    elevation) elevation "$@" ;;
    routing) routing "$@" ;;
    places) places "$@" ;;
    areas) areas ;;
    upload) upload "$@" ;;
    prune) prune "$@" ;;
    inspect) prepare_tool "$tool" "${tool_flags[@]}"; "$tool" inspect "$@" ;;
    selftest) prepare_tool "$tool" "${tool_flags[@]}"; "$tool" selftest ;;
    *) usage ;;
esac
