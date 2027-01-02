#!/usr/bin/env bash
#
# offline-countries.sh — cut the countries the app downloads out of the planet
# the OpenHikes map draws, and put them beside it on the tile server.
#
# An area is every country Natural Earth outlines, except the few too big for
# one download (Scripts/lib/offline-countries.json), which are cut by state or
# province instead (Scripts/lib/offline-countries/Areas.swift). Each is up to
# eight PMTiles archives, cut along its outline grown by a margin:
#
#   map         the basemap and the extras to zoom 14, and both at zoom 15,
#               which the app's Extra Detail adds
#   trails      the Community tab's day hikes (Trails.swift)
#   elevation   the heights, which the app's Elevation Data takes
#               (Elevation.swift)
#   routing     the trail graph (Routing.swift)
#   places      what a place search offers (Places.swift)
#
# The four Swift files, in Scripts/lib/offline-countries/, argue each set's
# margin. Everything is copied out of the archives the app's manifest names
# first, from a local copy or out of the R2 bucket `openhikes-tiles` with signed
# HTTP ranges, and read back through the app's own reader and held to the source
# before it is listed. `countries/manifest.json` lists the areas, with each
# file's size and SHA-256 and the outline the map draws; the app reads it from
# tiles.openhikes.app.
#
# *The offline countries* in AGENTS.md is what the app expects of them,
# OpenHikesTiles/OPERATIONS.md covers the refresh,
# and OpenHikes/Tiles/Countries/OfflineCountryManifest.swift the format.
#
# It is a development tool and is in no gate, though Scripts/run-script-tests.sh
# builds it and runs `selftest`.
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
#             there, given the same files, margins and bucket as the run that
#             started the list. Takes build's options.
#   build     Cut every area, or only those --only names (a region's code, or a
#             split country's for all its regions), into <dir> (default
#             .build/offline-countries/out) with its manifest.json. Each archive
#             is the first of its list in the app's manifest
#             (OpenHikes/Tiles/Vector/VectorTileArchiveManifest.json) unless an
#             option names another file. The basemap, the extras and the heights
#             are read from the local copies Scripts/vector-archives.sh,
#             Scripts/vector-extras.sh and build-elevation leave in
#             ~/Library/Caches/OpenHikes, where there are whole ones, which
#             makes cutting the world take hours rather than a day, and from the
#             bucket where not. The rest are read from the bucket unless an
#             option names the copy Scripts/trail-cells.sh left. The build is
#             named for the later of the basemap's and the extras' days. The
#             margins default to 3 km for the map, 50 for --trails, 5 for
#             --elevation and --routing and 15 for --places.
#   trails    Cut the day hikes of every area the server's manifest lists, or
#             only those --only names, for the build it lists each at and along
#             the Natural Earth outline its map was cut along, into <dir>
#             (default .build/offline-countries/trails) with a manifest of those
#             areas with the file added: what brings the squares to a build
#             already up, which `upload <dir>` then puts beside it.
#   elevation The same for the heights, into .build/offline-countries/elevation
#             by default.
#   routing   The same for the trail graph, into
#             .build/offline-countries/routing.
#   places    The same for the places, into .build/offline-countries/places.
#   upload    Put <dir>'s files in the bucket under countries/, each with its
#             SHA-256 beside it, skipping any already there with the same bytes
#             and refusing one there with others, then merge its manifest into
#             the server's and write that last, so the app never lists a file
#             that is not there yet. A file the manifest lists that <dir> does
#             not hold has to be in the bucket already, with the same bytes. A
#             file the server lists for the same build in a role <dir>'s
#             manifest lacks stays listed. The server's tile route serves only
#             the names it knows (OpenHikesTiles/worker.js), so a
#             file of a new role needs the route first. One upload or publish
#             runs at a time. --dry-run says what it would do.
#   prune     Delete every archive under countries/ of a build earlier than the
#             one the server's manifest lists for its area, and keep any other
#             the manifest does not list, since an upload puts its files up
#             before the manifest. An app that asks for a deleted one fails that
#             download, and tries again from the manifest it reads next.
#             --dry-run as for upload.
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
#   OPENHIKES_VECTOR_ARCHIVES_CACHE, OPENHIKES_VECTOR_EXTRAS_CACHE
#                     Where the basemap and the extras were left (default
#                     vector-archives and vector-extras in
#                     ~/Library/Caches/OpenHikes).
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
# shellcheck source=lib/lock.sh
source "$repository_root/Scripts/lib/lock.sh"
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

# The app's files the tool is compiled with, as they stand, which is why each
# imports nothing of the app's: the format, the reader, the manifest and the
# digest its files are checked by, and the squares' grids and files.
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

# How far round an area's outline its map reaches unless told otherwise, in
# kilometres. The tool has no margin of its own, for the map or for the squares
# below, so every cut names each.
default_margin=3

# The files of squares an area has beside its map, in the order they are cut
# and written down: each one's role, which is also its archive's list in the
# app's manifest, its command and what its options begin with; how far round
# the outline it reaches unless told otherwise, in kilometres; and what it
# holds.
square_roles=(trails elevation routing places)
square_default_margins=(50 5 5 15)
square_contents=("day hikes" "heights" "trail graph" "places")

# The first archive of `list` (basemaps, extras, trails, elevation, routing or
# places) in the app's manifest, which is what the app reads from.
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

# The archive to cut from: a local copy as large as the bucket's, or else the
# bucket's. A copy of another size is a download or a build cut short.
archive_source() {
    local name="$1" directory size remote
    for directory in "$archives_cache" "$extras_cache" "$elevation_cache"; do
        [[ -f "$directory/$name.pmtiles" ]] || continue
        size="$(stat -f %z "$directory/$name.pmtiles")"
        remote="$(r2_list "$name.pmtiles" / | awk -F '\t' -v key="$name.pmtiles" '$1 == key { print $2 }')" || exit 1
        [[ "$size" == "$remote" ]] \
            || die "$directory/$name.pmtiles is $size bytes and the bucket's ${remote:-is missing}; delete it, or name the file to cut from"
        printf '%s\n' "$directory/$name.pmtiles"
        return
    done
    printf 'r2:%s.pmtiles\n' "$name"
}

# `fetch_server_manifest <file> [may-be-missing]`: the server's list of areas,
# into <file>. A bucket with none stops the script, or with `may-be-missing`
# leaves no file.
fetch_server_manifest() {
    local file="$1" missing="${2:-}" status
    status="$(http_status r2_curl -o "$file" "$(r2_url countries/manifest.json)")"
    case "$status $missing" in
        "200 "*) ;;
        "404 may-be-missing") rm -f "$file" ;;
        *) die "R2 answered $status for countries/manifest.json" ;;
    esac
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

# Reads the options `build` and `publish` share into variables the caller has
# declared: `only`, `planet_file`, `extras_file`, `margin`, and in the order
# of `square_roles` `square_files` and `square_margins`. `own_option` is the
# one option that is the caller's alone, whose value goes to `own_value`.
read_cut_options() {
    local own_option="$1" index
    shift
    square_files=()
    for index in "${!square_roles[@]}"; do square_files+=(""); done
    margin="$default_margin"
    square_margins=("${square_default_margins[@]}")
    while [[ $# -gt 0 ]]; do
        case "$1" in
            "$own_option") require_value "$1" "${2:-}"; own_value="$2"; shift 2; continue ;;
            --only) require_value "$1" "${2:-}"; only="$2"; shift 2; continue ;;
            --planet) require_value "$1" "${2:-}"; planet_file="$2"; shift 2; continue ;;
            --extras) require_value "$1" "${2:-}"; extras_file="$2"; shift 2; continue ;;
            --margin-km) require_value "$1" "${2:-}"; margin="$2"; shift 2; continue ;;
        esac
        for index in "${!square_roles[@]}"; do
            case "$1" in
                "--${square_roles[index]}")
                    require_value "$1" "${2:-}"; square_files[index]="$2"; shift 2; continue 2 ;;
                "--${square_roles[index]}-margin-km")
                    require_value "$1" "${2:-}"; square_margins[index]="$2"; shift 2; continue 2 ;;
            esac
        done
        usage
    done
}

# Fills in each of the caller's `square_files` no option named, and gives
# `square_names` every set's archive.
find_square_files() {
    local index
    square_names=()
    for index in "${!square_roles[@]}"; do
        square_names[index]="$(archive_name "${square_roles[index]}")"
        [[ -n "${square_files[index]}" ]] || square_files[index]="$(archive_source "${square_names[index]}")"
    done
}

build() {
    local own_value="$repository_root/.build/offline-countries/out" planet_file="" extras_file="" only="" margin
    local square_files square_margins square_names index
    read_cut_options --out "$@"
    local out="$own_value"
    local basemap planet extras_name extras_day build
    basemap="$(archive_name basemaps)"
    planet="${basemap#planet-}"
    [[ "$planet" =~ ^[0-9]{8}$ ]] || die "the basemap $basemap is not named planet-YYYYMMDD"
    extras_name="$(archive_name extras)"
    [[ "$extras_name" =~ ^extras-([0-9]{8})(-[0-9]{2})?$ ]] \
        || die "the extras $extras_name are not named extras-YYYYMMDD-HH"
    extras_day="${BASH_REMATCH[1]}"
    # A build is named for the later of its two archives' days, so a cut over
    # new extras on the same basemap goes up under names of its own and is
    # offered to an installed app as an update. A second cut over the same two
    # days is refused at the upload.
    build="$planet"
    [[ "$extras_day" < "$build" ]] || build="$extras_day"
    local outline_file region_file
    outline_file="$(natural_earth_file "$outlines_url" "$outlines_sha256")"
    region_file="$(natural_earth_file "$regions_url" "$regions_sha256")"
    r2_load_keys
    [[ -n "$planet_file" ]] || planet_file="$(archive_source "$basemap")"
    [[ -n "$extras_file" ]] || extras_file="$(archive_source "$extras_name")"
    find_square_files
    # The manifest's first extras are of the generation it gives them, whether
    # they were found here or named, as `publish` names them. Any other extras
    # are of no generation this knows.
    local generation="" extras_file_name="${extras_file#r2:}"
    if [[ "${extras_file_name##*/}" == "$extras_name.pmtiles" ]]; then
        generation="$(extras_generation)"
    fi
    echo "offline-countries: cutting build $build from $planet_file, $extras_file$(printf ', %s' "${square_files[@]}")"
    prepare_tool "$tool" "${tool_flags[@]}"
    local arguments=(build --planet "$planet_file" --extras "$extras_file" --build "$build"
        --outlines "$outline_file" --regions "$region_file"
        --countries "$repository_root/Scripts/lib/offline-countries.json"
        --out "$out" --margin-km "$margin"
        --server "https://tiles.openhikes.app/$basemap")
    for index in "${!square_roles[@]}"; do
        arguments+=("--${square_roles[index]}" "${square_files[index]}"
            "--${square_roles[index]}-name" "${square_names[index]}"
            "--${square_roles[index]}-margin-km" "${square_margins[index]}")
    done
    [[ -z "$only" ]] || arguments+=(--only "$only")
    [[ -z "$generation" ]] || arguments+=(--extras-generation "$generation")
    "$tool" "${arguments[@]}"
    echo "offline-countries: built into $out"
}

upload() {
    [[ $# -ge 1 ]] || usage
    # How often a HEAD is asked again when it times out or R2 answers a server
    # error: one that fails ends the whole upload.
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
            # A file of the build that is up already, beside one this cut adds
            # to it: the manifest goes on promising it, so it has to be the
            # bucket's, byte for byte.
            head="$(r2_curl "${head_retries[@]}" -I "$base/$path")" || true
            status="$(head_status <<< "$head")"
            [[ "$status" == 200 || "$status" == 404 ]] || die "R2 answered ${status:-nothing} when asked for $path"
            [[ "$status" == 200 ]] || die "the manifest lists $name, which is neither in $dir nor in the bucket"
            remote_size="$(head_field content-length <<< "$head")"
            remote_sha256="$(head_field x-amz-meta-sha256 <<< "$head")"
            [[ "$remote_size" == "$bytes" && "$remote_sha256" == "$sha256" ]] \
                || die "$path is in the bucket, and not as the manifest describes it"
            echo "offline-countries: $path is already there"
            continue
        fi
        local_size="$(stat -f %z "$dir/$name")"
        [[ "$local_size" == "$bytes" ]] || die "$name is $local_size bytes, and the manifest says $bytes"
        [[ "$(shasum -a 256 "$dir/$name" | cut -d ' ' -f 1)" == "$sha256" ]] \
            || die "$name is not the file the manifest describes"
        head="$(r2_curl "${head_retries[@]}" -I "$base/$path")" || true
        status="$(head_status <<< "$head")"
        case "$status" in
            404) ;;
            200)
                # An app throws away a download whose SHA-256 is not the one the
                # manifest promised, so a name already taken is reused only for
                # the same bytes. An upload from here names its digest beside
                # the object; one put there without it is read back to be sure.
                remote_size="$(head_field content-length <<< "$head")"
                [[ "$remote_size" == "$local_size" ]] \
                    || die "$path is in the bucket at $remote_size bytes; a build goes under a new date"
                remote_sha256="$(head_field x-amz-meta-sha256 <<< "$head")"
                if [[ -z "$remote_sha256" ]]; then
                    remote_sha256="$(r2_curl -f "$base/$path" | shasum -a 256 | cut -d ' ' -f 1)" \
                        || die "could not read $path back from the bucket"
                fi
                [[ "$remote_sha256" == "$sha256" ]] \
                    || die "$path is in the bucket with other bytes; a build goes under a new date"
                echo "offline-countries: $path is already there"
                continue
                ;;
            *) die "R2 answered ${status:-nothing} when asked for $path" ;;
        esac
        if [[ "$dry_run" == true ]]; then
            echo "offline-countries: would upload $path ($local_size bytes)"
            continue
        fi
        if (( local_size > largest_put )); then
            # Over the 5 GiB R2 takes in one request (Antarctica's heights): in
            # parts.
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
            remote_sha256="$(r2_curl "${head_retries[@]}" -I "$base/$path" \
                | head_field x-amz-meta-sha256)" || true
            [[ "$remote_sha256" == "$sha256" ]] || die "$path reached the bucket from another upload first"
            status=200
        fi
        [[ "$status" == 200 ]] || die "R2 answered $status to the upload of $path"
        echo "offline-countries: uploaded $path ($local_size bytes)"
    done <<< "$listing"

    local server_manifest="$dir/.server-manifest.json" merged="$dir/.merged-manifest.json"
    fetch_server_manifest "$server_manifest" may-be-missing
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
    local own_value=20 planet_file="" extras_file="" only="" margin
    local square_files square_margins square_names index
    read_cut_options --batch "$@"
    local batch_size="$own_value"
    [[ "$batch_size" =~ ^[1-9][0-9]*$ ]] || usage
    local basemap extras work
    basemap="$(archive_name basemaps)"
    extras="$(archive_name extras)"
    work="$build_dir/publish-$basemap-$extras"
    # The areas listed done are one build, so the first run of a list writes
    # down what it cuts from, along which margins and into which bucket, and a
    # run given anything else is refused.
    r2_load_keys
    [[ -n "$planet_file" ]] || planet_file="$(archive_source "$basemap")"
    [[ -n "$extras_file" ]] || extras_file="$(archive_source "$extras")"
    find_square_files
    local settings
    settings="$(
        printf 'planet %s\nextras %s\nmargin %s km\n' \
            "$(source_identity "$planet_file")" "$(source_identity "$extras_file")" "$margin"
        for index in "${!square_roles[@]}"; do
            printf '%s %s\n%s margin %s km\n' "${square_roles[index]}" "$(source_identity "${square_files[index]}")" \
                "${square_roles[index]}" "${square_margins[index]}"
        done
        printf 'bucket %s/%s' "$R2_ACCOUNT_ID" "$R2_BUCKET"
    )"
    if [[ -s "$work/done.txt" && "$(cat "$work/settings.txt" 2>/dev/null)" != "$settings" ]]; then
        die "$work lists areas put up with other settings than these:
$settings
Go on with the ones it was started with, or delete it to start over:
$(cat "$work/settings.txt" 2>/dev/null || echo "(none recorded)")"
    fi
    # Read whole before it is used, so a tool that fails stops the run rather
    # than reading as no areas left to publish.
    local area_list id remaining=()
    area_list="$(areas ${only:+--only "$only"})" || die "could not list the areas; nothing was published"
    [[ -n "$area_list" ]] || die "the tool listed no areas; nothing was published"
    mkdir -p "$work"
    touch "$work/done.txt"
    [[ -s "$work/done.txt" ]] || printf '%s\n' "$settings" > "$work/settings.txt"
    while IFS=$'\t' read -r id _; do
        grep -qx "$id" "$work/done.txt" || remaining+=("$id")
    done <<< "$area_list"
    echo "offline-countries: ${#remaining[@]} areas to publish, $(wc -l < "$work/done.txt" | tr -d ' ') already up"
    # What every batch is cut from, as `build` takes it.
    local cut_options=(--planet "$planet_file" --extras "$extras_file" --margin-km "$margin")
    for index in "${!square_roles[@]}"; do
        cut_options+=("--${square_roles[index]}" "${square_files[index]}"
            "--${square_roles[index]}-margin-km" "${square_margins[index]}")
    done
    local start batch
    for (( start = 0; start < ${#remaining[@]}; start += batch_size )); do
        batch=("${remaining[@]:start:batch_size}")
        rm -rf "$work/batch"
        build --only "$(IFS=,; echo "${batch[*]}")" --out "$work/batch" "${cut_options[@]}"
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
    local manifest="$build_dir/.server-manifest.json"
    fetch_server_manifest "$manifest"
    local listed objects keys path
    listed="$("$tool" files "$manifest" | cut -f 1)"
    [[ -n "$listed" ]] || die "countries/manifest.json lists no files; prune nothing without them"
    objects="$(r2_list countries/)"
    keys="$(cut -f 1 <<< "$objects")"
    while IFS= read -r path; do
        grep -qxF "$path" <<< "$keys" \
            || die "the manifest lists $path, which the bucket does not hold; prune nothing until it does"
    done <<< "$listed"
    # Only a file of a build earlier than the one listed for its area goes: an
    # area's listed build only rises (`merge` refuses an earlier one), so
    # nothing lists that file again. A later build's, an unlisted area's, or a
    # name no build gives is kept, because an upload puts its files up before
    # the manifest that lists them.
    #
    # A file's area and build are read off its name,
    # `countries/<area>[-detail][-extras]-<build>.pmtiles` or
    # `countries/<area>-<role>-<build>.pmtiles` for the four sets of squares.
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

# `trails`, `elevation`, `routing` and `places`: that file of the areas the
# server lists, for the builds it lists them at, as Usage says.
add_role() {
    local role="$1" out only="" file="" margin="" contents="" index
    shift
    out="$repository_root/.build/offline-countries/$role"
    for index in "${!square_roles[@]}"; do
        [[ "${square_roles[index]}" == "$role" ]] || continue
        margin="${square_default_margins[index]}"
        contents="${square_contents[index]}"
    done
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --out) require_value "$1" "${2:-}"; out="$2"; shift 2 ;;
            --only) require_value "$1" "${2:-}"; only="$2"; shift 2 ;;
            "--$role") require_value "$1" "${2:-}"; file="$2"; shift 2 ;;
            "--$role-margin-km") require_value "$1" "${2:-}"; margin="$2"; shift 2 ;;
            *) usage ;;
        esac
    done
    r2_load_keys
    prepare_tool "$tool" "${tool_flags[@]}"
    local name manifest="$build_dir/.server-manifest.json"
    name="$(archive_name "$role")"
    [[ -n "$file" ]] || file="$(archive_source "$name")"
    mkdir -p "$build_dir"
    fetch_server_manifest "$manifest"
    echo "offline-countries: cutting the $contents of the listed areas from $file"
    # The outlines the map was cut along, which the file is cut along too.
    local outline_file region_file
    outline_file="$(natural_earth_file "$outlines_url" "$outlines_sha256")"
    region_file="$(natural_earth_file "$regions_url" "$regions_sha256")"
    local arguments=("$role" --manifest "$manifest" "--$role" "$file" "--$role-name" "$name"
        "--$role-margin-km" "$margin" --out "$out" --server "https://tiles.openhikes.app"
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
        --regions "$(natural_earth_file "$regions_url" "$regions_sha256")" "$@"
}

# One `publish` or `upload` at a time on this Mac. Each reads the server's list,
# adds its areas and writes the whole back, so of two at once the later would
# drop the earlier's areas.
take_upload_lock() {
    local lock="$cache/upload.lock"
    mkdir -p "$cache"
    take_lock "$lock" || die "another upload is running (PID ${lock_holder:-unknown}), which holds $lock"
    trap 'rm -rf "$cache/upload.lock"' EXIT
}

[[ $# -ge 1 ]] || usage
command="$1"
shift
case "$command" in
    publish) take_upload_lock; publish "$@" ;;
    build) build "$@" ;;
    trails | elevation | routing | places) add_role "$command" "$@" ;;
    areas) areas ;;
    upload) [[ "${2:-}" == "--dry-run" ]] || take_upload_lock; upload "$@" ;;
    prune) prune "$@" ;;
    inspect) prepare_tool "$tool" "${tool_flags[@]}"; "$tool" inspect "$@" ;;
    selftest) prepare_tool "$tool" "${tool_flags[@]}"; "$tool" selftest ;;
    *) usage ;;
esac
