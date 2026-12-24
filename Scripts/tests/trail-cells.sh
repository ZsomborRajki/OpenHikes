#!/usr/bin/env bash

source "$(dirname "${BASH_SOURCE[0]}")/support.sh"

# What trail-cells.sh hands osmium, and what the tool it compiles makes of the
# answer, is asserted against an extract small enough to read: eight relations
# and five ways, written out below as OPL. The tool is compiled into the work
# directory.
trail_cells="$repository_root/Scripts/trail-cells.sh"
cells_work="$work/trail-cells"
mkdir -p "$cells_work"
export OPENHIKES_TRAIL_CELLS_BUILD="$cells_work/tool"
: > "$cells_work/extract.osm.pbf"

# One relation of each kind the build tells apart. The first is filed, and its
# name carries every character OPL escapes; the last is filed elsewhere, so the
# build has two squares to write.
{
    printf '%s\n' 'r100 Tname=Near%20%Loop%2c%%20%east%20%%3d%%20%west%20%%40%%20%100%25%,route=hiking,type=route Mw10@,w11@forward,n5@guidepost'
    printf '%s\n' 'r101 Tname=Runs%20%Out,route=hiking Mw11@,w12@'
    printf '%s\n' 'r102 Troute=hiking Mw10@'
    printf '%s\n' 'r103 Tname=A%20%Stage,route=foot Mw10@'
    printf '%s\n' 'r104 Tname=Long%20%Way,route=hiking Mw13@'
    printf 'r105 Tname=Crowd,route=hiking M'
    for (( member = 0; member < 499; member++ )); do printf 'w10@,'; done
    printf 'w10@\n'
    printf '%s\n' 'r106 Tname=Of%20%Stages,route=hiking Mr100@'
    printf '%s\n' 'r107 Tname=Elsewhere,route=hiking Mw14@'
} > "$cells_work/relations.opl"
# Way 12 has a node the extract holds no position for, as a way that crosses
# out of a regional extract does; way 13 is thirty-three kilometres long.
cat > "$cells_work/ways.opl" <<'EOF'
w10 Thighway=path Nn1x12.97y47.62,n2x12.9750006y47.6240004
w11 Thighway=path Nn2x12.9750006y47.6240004,n3x12.98y47.628
w12 Thighway=path Nn3x12.98y47.628,n4xy
w13 Thighway=track Nn1x12.97y47.62,n6x12.97y47.92
w14 Thighway=path Nn7x14y46,n8x14.01y46.01
EOF
export STUB_OSMIUM_RELATIONS="$cells_work/relations.opl"
export STUB_OSMIUM_WAYS="$cells_work/ways.opl"
export STUB_OSMIUM_TIMESTAMP="2026-11-12T21:23:05Z"

run_script "trail-cells build needs a value with --out" \
    "$trail_cells" build "$cells_work/extract.osm.pbf" --out --world
if expect_status 2 && expect_contains "$output" "Missing value for --out" "the error"; then
    if [[ -z "$calls" ]]; then pass; else fail "called something first" "$calls"; fi
fi

run_script "trail-cells build-elevation needs a value with --area" \
    "$trail_cells" build-elevation --area --jobs 2
if expect_status 2 && expect_contains "$output" "Missing value for --area" "the error"; then
    if [[ -z "$calls" ]]; then pass; else fail "called something first" "$calls"; fi
fi

cells_squares="$cells_work/squares"
run_script "trail-cells build hands osmium its four steps, asks for positions on the ways, and files what is left" \
    "$trail_cells" build "$cells_work/extract.osm.pbf" --out "$cells_squares" --world
if expect_status 0 \
    && expect_contains "$calls" \
        "osmium tags-filter $cells_work/extract.osm.pbf r/route=hiking -o $cells_squares.work/hiking.osm.pbf --overwrite" \
        "the recorded calls" \
    && expect_contains "$calls" \
        "osmium add-locations-to-ways $cells_squares.work/hiking.osm.pbf --ignore-missing-nodes -o $cells_squares.work/located.osm.pbf --overwrite" \
        "the recorded calls" \
    && expect_contains "$calls" "-t relation -f opl,add_metadata=false -o $cells_squares.work/relations.opl" \
        "the recorded calls" \
    && expect_contains "$calls" "-t way -f opl,add_metadata=false,locations_on_ways=true -o $cells_squares.work/ways.opl" \
        "the recorded calls" \
    && expect_contains "$calls" "osmium fileinfo -g header.option.osmosis_replication_timestamp" "the recorded calls" \
    && expect_contains "$output" "Read 8 relations." "the summary" \
    && expect_contains "$output" "left out 1 not tagged route=hiking" "the summary" \
    && expect_contains "$output" "left out 1 without a name" "the summary" \
    && expect_contains "$output" "left out 1 with too many members" "the summary" \
    && expect_contains "$output" "left out 1 with no member ways" "the summary" \
    && expect_contains "$output" "left out 1 running out of the extract" "the summary" \
    && expect_contains "$output" "left out 1 wider than a day hike" "the summary" \
    && expect_contains "$output" "Filed 2 routes (6 points) in 2 squares" "the summary" \
    && expect_contains "$output" "Marked complete" "the summary"; then
    if [[ -e "$cells_squares.work" ]]; then
        fail "the working files were left behind"
    elif [[ "$(ls "$cells_squares/cells")" != $'trails1_544_776.cell\ntrails1_550_771.cell' ]]; then
        fail "the squares are not the two the routes are in" "$(ls "$cells_squares/cells")"
    else
        pass
    fi
fi

# What the app's decoder is held to as well, in TrailCellFileTests: the two
# ways in member order with their roles, OpenStreetMap's seventh decimal
# rounded away, and the name with its escapes undone.
cells_expected='{"relations":[{"id":100,"tags":{"name":"Near Loop, east = west @ 100%","route":"hiking","type":"route"},"ways":[{"points":[[47620000,12970000],[47624000,12975001]],"role":""},{"points":[[47624000,12975001],[47628000,12980000]],"role":"forward"}]}],"scale":1000000}'
run_script "trail-cells inspect reads back the route the square was built from" \
    "$trail_cells" inspect "$cells_squares/cells/trails1_550_771.cell" --json
if expect_status 0; then
    if [[ "$output" == "$cells_expected" ]]; then
        pass
    else
        fail "the square does not hold the route" "$output"
    fi
fi

current="trail-cells build records what the squares cover and when the data was current"
cells_manifest="$(cat "$cells_squares/manifest.json")"
if expect_contains "$cells_manifest" '"complete" : true' "the manifest" \
    && expect_contains "$cells_manifest" '"osmTimestamp" : "2026-11-12T21:23:05Z"' "the manifest" \
    && expect_contains "$cells_manifest" '"routeCount" : 2' "the manifest"; then
    pass
fi

# The hiking-routes layer's build keeps every hiking relation, named or not,
# long or not, with its ways each once — way 12 has no position. Its extract
# is the day hikes' and four relations more, for the two things only it
# decides. A way is filed under the topmost relations it is part of: way 14
# is a stage of a national trail, which is the trail and not one more route,
# and the trail is part of an E-path, which is one more, so the way is the
# trail's, the E-path's and the unmarked route's, and international enough
# for the overview. A route that is only proposed is not filed at all, and nor
# is a network of the trail's own network that lists it: a network gathers
# routes and is not one, and taken for one it would be the trail's topmost
# relation, and the trail's name and sign would go. The ways with no network
# on them are too local for a country's view, so the region level has way
# 14's square alone.
{
    cat "$cells_work/relations.opl"
    printf '%s\n' 'r108 Tname=Trail,network=nwn,route=hiking,type=superroute Mr109@'
    printf '%s\n' 'r109 Tname=Stage,network=nwn,ref=S1,route=hiking Mw14@'
    printf '%s\n' 'r110 Tname=E-Path,network=iwn,ref=E1,route=hiking,type=superroute Mr108@'
    printf '%s\n' 'r111 Tname=Planned,ref=P1,route=hiking,state=proposed Mw14@'
    printf '%s\n' 'r112 Tname=Every%20%Trail,network=nwn,route=hiking,type=network Mr108@'
} > "$cells_work/routes-relations.opl"
routes_squares="$cells_work/routes"
STUB_OSMIUM_RELATIONS="$cells_work/routes-relations.opl" \
    run_script "trail-cells build-routes files every hiking route's ways at each level of detail" \
    "$trail_cells" build-routes "$cells_work/extract.osm.pbf" --out "$routes_squares" --world
routes_expected_files=$'routes1_z10_136_194.cell\nroutes1_z12_272_388.cell\nroutes1_z12_275_385.cell\nroutes1_z14_544_776.cell\nroutes1_z14_550_771.cell\nroutes1_z14_551_771.cell\nroutes1_z7_34_48.cell'
if expect_status 0 \
    && expect_contains "$calls" \
        "osmium tags-filter $cells_work/extract.osm.pbf r/route=hiking -o $routes_squares.work/hiking.osm.pbf --overwrite" \
        "the recorded calls" \
    && expect_contains "$output" "Read 13 relations: 10 hiking routes, 4 ways and 8 points." "the summary" \
    && expect_contains "$output" "overview (zoom 7 on): 1 squares" "the summary" \
    && expect_contains "$output" "region (zoom 10 on): 1 squares" "the summary" \
    && expect_contains "$output" "detail (zoom 14 on): 3 squares" "the summary" \
    && expect_contains "$output" "Marked complete" "the summary"; then
    routes_manifest="$(cat "$routes_squares/routes-manifest.json")"
    if [[ "$(ls "$routes_squares/cells")" != "$routes_expected_files" ]]; then
        fail "the squares are not the ones the ways are in" "$(ls "$routes_squares/cells")"
    elif [[ "$routes_manifest" != *'"kind" : "routes"'* || "$routes_manifest" != *'"complete" : true'* ]]; then
        fail "the manifest does not say it is the layer's, or that it is the world" "$routes_manifest"
    elif [[ -e "$routes_squares/manifest.json" ]]; then
        # The one name a tool from before the layer reads: it would take
        # these squares for the day hikes', and delete every one of theirs.
        fail "the layer's manifest was written where the day hikes' goes"
    else
        pass
    fi
fi

# Ways 10 and 11 and the first of way 13's two squares: six routes — the
# relation that holds the loop as a stage among them, because neither names a
# network — a path four of them share drawn once, and the way that crosses
# the edge carried whole into both squares it touches.
run_script "trail-cells inspect reads a hiking-routes square" \
    "$trail_cells" inspect "$routes_squares/cells/routes1_z14_550_771.cell"
if expect_status 0 \
    && expect_contains "$output" "scale 1000000, 6 routes, 3 lines, 6 points" "the square"; then
    pass
fi

run_script "trail-cells build-routes files a stage under the routes it is a stage of, and no proposed route or network" \
    "$trail_cells" inspect "$routes_squares/cells/routes1_z14_544_776.cell"
if expect_status 0 \
    && expect_contains "$output" "scale 1000000, 3 routes, 1 lines, 2 points" "the square" \
    && expect_contains "$output" $'107\t-\t-\tElsewhere' "the square" \
    && expect_contains "$output" $'108\tnwn\t-\tTrail' "the square" \
    && expect_contains "$output" $'110\tiwn\tE1\tE-Path' "the square"; then
    if [[ "$output" == *Stage* || "$output" == *Planned* || "$output" == *"Every Trail"* ]]; then
        fail "the stage, the proposed route or the network was filed as a route of its own" "$output"
    else
        pass
    fi
fi

# The same square as JSON: the line once, at the most important network among
# its routes, with OpenStreetMap's own tags on each route and nothing else.
routes_expected='{"lines":[{"network":"international","points":[[46000000,14000000],[46010000,14010000]],"routes":[0,1,2]}],"routes":[{"id":107,"tags":{"name":"Elsewhere"}},{"id":108,"tags":{"name":"Trail","network":"nwn"}},{"id":110,"tags":{"name":"E-Path","network":"iwn","ref":"E1"}}],"scale":1000000}'
run_script "trail-cells inspect writes a hiking-routes square as JSON when asked" \
    "$trail_cells" inspect "$routes_squares/cells/routes1_z14_544_776.cell" --json
if expect_status 0; then
    if [[ "$output" == "$routes_expected" ]]; then
        pass
    else
        fail "the square is not the JSON it holds" "$output"
    fi
fi

# A way across the date line, as OpenStreetMap writes one: from 179.9° to
# −179.9° where the line crosses Fiji, with a node either side of it. Read as
# plain numbers its middle step runs round the world and is filed in every
# column. Read the short way, it is in the column either side of ±180° at each
# level, and the line is straight, so a level that simplifies keeps its two ends
# alone.
printf '%s\n' 'r200 Tname=Date%20%Line,network=nwn,route=hiking,type=route Mw200@' \
    > "$cells_work/dateline-relations.opl"
printf '%s\n' 'w200 Thighway=path Nn200x179.9y-16.8,n201x179.95y-16.8,n202x-179.95y-16.8,n203x-179.9y-16.8' \
    > "$cells_work/dateline-ways.opl"
dateline_squares="$cells_work/dateline"
STUB_OSMIUM_RELATIONS="$cells_work/dateline-relations.opl" STUB_OSMIUM_WAYS="$cells_work/dateline-ways.opl" \
    run_script "trail-cells build-routes files a way across the date line either side of it, and nowhere else" \
    "$trail_cells" build-routes "$cells_work/extract.osm.pbf" --out "$dateline_squares" --world
dateline_expected_files=$'routes1_z10_73_0.cell\nroutes1_z10_73_359.cell\nroutes1_z12_146_0.cell\nroutes1_z12_146_719.cell\nroutes1_z14_292_0.cell\nroutes1_z14_292_1439.cell\nroutes1_z7_18_0.cell\nroutes1_z7_18_89.cell'
if expect_status 0 \
    && expect_contains "$output" "overview (zoom 7 on): 2 squares" "the summary" \
    && expect_contains "$output" "region (zoom 10 on): 2 squares" "the summary" \
    && expect_contains "$output" "area (zoom 12 on): 2 squares" "the summary" \
    && expect_contains "$output" "detail (zoom 14 on): 2 squares" "the summary"; then
    dateline_files="$(ls "$dateline_squares/cells")"
    if [[ "$dateline_files" == *routes1_z14_292_720.cell* || "$dateline_files" == *routes1_z7_18_45.cell* ]]; then
        fail "the way was filed at Greenwich" "$dateline_files"
    elif [[ "$dateline_files" != "$dateline_expected_files" ]]; then
        fail "the squares are not the column either side of the line at each level" "$dateline_files"
    else
        pass
    fi
fi

# Each side's square holds the steps that touch it as they are written, the
# one across the line among them, as a square holds any step across its edge.
dateline_route='"routes":[0]}],"routes":[{"id":200,"tags":{"name":"Date Line","network":"nwn"}}],"scale":1000000}'
dateline_west='{"lines":[{"network":"national","points":[[-16800000,179900000],[-16800000,179950000],[-16800000,-179950000]],'
dateline_east='{"lines":[{"network":"national","points":[[-16800000,179950000],[-16800000,-179950000],[-16800000,-179900000]],'
run_script "trail-cells build-routes keeps the step across the date line in the square west of it" \
    "$trail_cells" inspect "$dateline_squares/cells/routes1_z14_292_1439.cell" --json
if expect_status 0; then
    if [[ "$output" == "$dateline_west$dateline_route" ]]; then
        pass
    else
        fail "the square does not hold the way up to and across the line" "$output"
    fi
fi

run_script "trail-cells build-routes keeps the step across the date line in the square east of it" \
    "$trail_cells" inspect "$dateline_squares/cells/routes1_z14_292_0.cell" --json
if expect_status 0; then
    if [[ "$output" == "$dateline_east$dateline_route" ]]; then
        pass
    else
        fail "the square does not hold the way across the line and on" "$output"
    fi
fi

run_script "trail-cells build-routes simplifies a way across the date line as the ground it covers" \
    "$trail_cells" inspect "$dateline_squares/cells/routes1_z7_18_89.cell"
if expect_status 0 \
    && expect_contains "$output" "scale 10000, 1 routes, 1 lines, 2 points" "the square"; then
    pass
fi

# The layer's squares are planned against the layer's own manifest: an empty
# database means every square is sent and nothing of the day hikes' is read.
printf '%s\n' '{ "manifestExists": false, "complete": false, "listed": [], "digests": {} }' \
    > "$cells_work/routes-remote.json"
run_script "trail-cells upload plans the hiking-routes layer's squares under its own manifest" \
    "$trail_cells" upload "$routes_squares" --environment development --dry-run --against "$cells_work/routes-remote.json"
if expect_status 0 \
    && expect_contains "$output" \
        "iCloud.tappium.com.OpenHikes, development, routes1_manifest: 7 squares to upload, 0 to delete, 0 unchanged." \
        "the plan"; then
    pass
fi

# The places' build files what a place search would have been handed: a node
# of any kind, and a way or a relation only of a kind mapped as an area. Node 4
# is a guidepost and node 5 has no tags; way 11 is a car park drawn as an area,
# which the search asks for as nodes alone; node 7 has no position, way 12 runs
# out of the extract, and so does relation 44's one node; relation 41 is a
# route. The hut is placed at
# the middle of its outline's box, the multipolygon hut at the middle of its two
# ways' boxes, the campsite relation 42 by its two untagged nodes alone and 43
# by its fence and its node together, as Overpass's `out center` places them.
# Way 16 crosses 13°E, so it is filed under the squares on both sides. A tag no
# place is read from is left behind.
cat > "$cells_work/place-nodes.opl" <<'PLACES'
n1 Tele=2522,name=Hoher%20%Goell,natural=peak,source=survey x13.0670457 y47.5937383
n2 Tnatural=spring x12.97 y47.62
n3 Tamenity=parking x12.98 y47.63
n4 Ttourism=information x12.99 y47.64
n5 T x12.9 y47.6
n6 Tnatural=peak x14.5 y46.5
n7 Tnatural=saddle x y
n50 T x13.1 y47.5
n51 T x13.2 y47.52
n52 T x13.3 y47.64
PLACES
cat > "$cells_work/place-ways.opl" <<'PLACES'
w10 Tname=Hut,tourism=alpine_hut Nn20x12.95y47.61,n21x12.96y47.61,n22x12.96y47.62,n20x12.95y47.61
w11 Tamenity=parking Nn23x12.9y47.6,n24x12.91y47.61
w12 Tamenity=shelter Nn25x12.9y47.6,n26xy
w13 Tbuilding=yes Nn30x13.01y47.65,n31x13.03y47.67
w14 Tbuilding=yes Nn32x13.02y47.66,n33x13.04y47.66
w15 Tbarrier=fence Nn34x13.3y47.6,n35x13.31y47.61
w16 Tname=Across,tourism=camp_site Nn36x12.99y47.7,n37x13.01y47.71
PLACES
cat > "$cells_work/place-relations.opl" <<'PLACES'
r40 Ttourism=wilderness_hut,type=multipolygon Mw13@outer,w14@outer
r41 Tname=Loop,route=hiking Mw10@
r42 Ttourism=camp_site,type=site Mn50@,n51@
r43 Ttourism=camp_site,type=site Mw15@perimeter,n52@entrance
r44 Tamenity=shelter,type=site Mn99@
PLACES
places_squares="$cells_work/places"
STUB_OSMIUM_NODES="$cells_work/place-nodes.opl" \
    STUB_OSMIUM_WAYS="$cells_work/place-ways.opl" \
    STUB_OSMIUM_RELATIONS="$cells_work/place-relations.opl" \
    run_script "trail-cells build-places asks osmium for the places the app searches for, and files them where they stand" \
    "$trail_cells" build-places "$cells_work/extract.osm.pbf" --out "$places_squares" --world
place_filters="n/amenity=drinking_water,parking n/natural=peak,saddle,spring n/tourism=viewpoint n/waterway=waterfall"
place_filters+=" nwr/amenity=shelter nwr/tourism=alpine_hut,wilderness_hut,camp_site"
if expect_status 0 \
    && expect_contains "$calls" \
        "osmium tags-filter $cells_work/extract.osm.pbf $place_filters -o $places_squares.work/places.osm.pbf --overwrite" \
        "the recorded calls" \
    && expect_contains "$calls" \
        "osmium add-locations-to-ways $places_squares.work/places.osm.pbf --ignore-missing-nodes --keep-member-nodes" \
        "the recorded calls" \
    && expect_contains "$calls" "-t node -f opl,add_metadata=false -o $places_squares.work/nodes.opl" \
        "the recorded calls" \
    && expect_contains "$output" "Filed 9 places — 4 nodes, 2 ways and 3 relations — in 3 squares" "the summary" \
    && expect_contains "$output" "left out 3 running out of the extract" "the summary" \
    && expect_contains "$output" "filed 1 under more than one square" "the summary" \
    && expect_contains "$output" "Marked complete" "the summary"; then
    places_manifest="$(cat "$places_squares/places-manifest.json")"
    if [[ "$(ls "$places_squares/cells")" != $'places1_136_194.cell\nplaces1_137_192.cell\nplaces1_137_193.cell' ]]; then
        fail "the squares are not the ones the places stand in" "$(ls "$places_squares/cells")"
    elif [[ "$places_manifest" != *'"kind" : "places"'* || "$places_manifest" != *'"routeCount" : 9'* ]]; then
        fail "the manifest does not say it is the places', or how many there are" "$places_manifest"
    elif [[ -e "$places_squares/manifest.json" ]]; then
        fail "the places' manifest was written where the day hikes' goes"
    else
        pass
    fi
fi

# What the app's decoder is held to as well, in PlaceSquareFileTests: by
# element and then by id, OpenStreetMap's seventh decimal rounded away, each
# place's box beside its pin, and only the tags a place is read from. The
# campsite across 13°E is here, west of its own middle.
places_expected='{"places":[{"box":[47620000,12970000,47620000,12970000],"element":"node","id":2,"point":[47620000,12970000],"tags":{"natural":"spring"}},{"box":[47630000,12980000,47630000,12980000],"element":"node","id":3,"point":[47630000,12980000],"tags":{"amenity":"parking"}},{"box":[47610000,12950000,47620000,12960000],"element":"way","id":10,"point":[47615000,12955000],"tags":{"name":"Hut","tourism":"alpine_hut"}},{"box":[47700000,12990000,47710000,13010000],"element":"way","id":16,"point":[47705000,13000000],"tags":{"name":"Across","tourism":"camp_site"}}],"scale":1000000}'
run_script "trail-cells inspect reads back the places a square was built from" \
    "$trail_cells" inspect "$places_squares/cells/places1_137_192.cell" --json
if expect_status 0; then
    if [[ "$output" == "$places_expected" ]]; then
        pass
    else
        fail "the square does not hold the places" "$output"
    fi
fi

run_script "trail-cells build-places places a relation by its member nodes and ways, and keeps a place's name unescaped" \
    "$trail_cells" inspect "$places_squares/cells/places1_137_193.cell"
if expect_status 0 \
    && expect_contains "$output" "scale 1000000, 5 places" "the square" \
    && expect_contains "$output" $'node/1\t47593738 13067046\tHoher Goell' "the square" \
    && expect_contains "$output" $'way/16\t47705000 13000000\tAcross' "the square" \
    && expect_contains "$output" $'relation/40\t47660000 13025000\t' "the square" \
    && expect_contains "$output" $'relation/42\t47510000 13150000\t' "the square" \
    && expect_contains "$output" $'relation/43\t47620000 13305000\t' "the square" \
    && expect_absent "$output" "relation/44" "the square" \
    && expect_absent "$output" "survey" "the square"; then
    pass
fi

run_script "trail-cells upload plans the places' squares under their own manifest" \
    "$trail_cells" upload "$places_squares" --environment development --dry-run --against "$cells_work/routes-remote.json"
if expect_status 0 \
    && expect_contains "$output" \
        "iCloud.tappium.com.OpenHikes, development, places1_manifest: 3 squares to upload, 0 to delete, 0 unchanged." \
        "the plan"; then
    pass
fi

# The trail graph's build files every trail that may be walked, whole, with its
# nodes' ids, under every square its box touches, and names it after the first
# hiking route it is part of. Way 301 is private, way 303 is a road, which only
# the maker routes over, and way 304 runs out of the extract; way 302 reaches
# west over a square's edge, so it is filed under both squares, and a cycle
# route names nothing.
cat > "$cells_work/graph-relations.opl" <<'GRAPH'
r200 Tname=Zugspitzweg,route=hiking Mw300@,w301@
r201 Tname=Alpine%20%Route,route=hiking Mw300@
r202 Tref=E4,route=hiking Mw302@
r203 Tname=Velo,route=bicycle Mw300@
GRAPH
cat > "$cells_work/graph-ways.opl" <<'GRAPH'
w300 Thighway=path,name=Local%20%Path,surface=gravel,source=survey Nn1x12.86y47.63,n2x12.86y47.631
w301 Thighway=track,access=private Nn2x12.86y47.631,n3x12.87y47.632
w302 Thighway=footway,access=private,foot=designated Nn3x12.87y47.632,n4x12.65y47.632
w303 Thighway=residential Nn5x12.86y47.63,n6x12.861y47.63
w304 Thighway=path Nn7xy,n8x12.86y47.63
GRAPH
graph_squares="$cells_work/graph"
STUB_OSMIUM_WAYS="$cells_work/graph-ways.opl" \
    STUB_OSMIUM_RELATIONS="$cells_work/graph-relations.opl" \
    run_script "trail-cells build-graph asks osmium for the trails and the hiking routes, and files every trail it may walk" \
    "$trail_cells" build-graph "$cells_work/extract.osm.pbf" --out "$graph_squares" --world
if expect_status 0 \
    && expect_contains "$calls" \
        "osmium tags-filter $cells_work/extract.osm.pbf r/route=hiking w/highway=bridleway,cycleway,footway,path,steps,track,via_ferrata -o $graph_squares.work/graph.osm.pbf --overwrite" \
        "the recorded calls" \
    && expect_absent "$calls" "-o $graph_squares.work/nodes.opl" "the recorded calls" \
    && expect_contains "$output" "Filed 2 trails (4 nodes) in 2 squares" "the summary" \
    && expect_contains "$output" "left out 1 that may not be walked" "the summary" \
    && expect_contains "$output" "left out 1 running out of the extract" "the summary" \
    && expect_contains "$output" "Marked complete" "the summary"; then
    graph_manifest="$(cat "$graph_squares/graph-manifest.json")"
    if [[ "$(ls "$graph_squares/cells")" != $'graph1_z10_547_357.cell\ngraph1_z10_548_357.cell' ]]; then
        fail "the squares are not the ones the trails touch" "$(ls "$graph_squares/cells")"
    elif [[ "$graph_manifest" != *'"kind" : "graph"'* || -e "$graph_squares/manifest.json" ]]; then
        fail "the manifest does not say it is the trail graph's, or was written where the day hikes' goes" \
            "$graph_manifest"
    elif [[ -e "$graph_squares.spool" ]]; then
        fail "the spool was left behind"
    else
        pass
    fi
fi

# What the app reads a region out of, held to Overpass's graph in
# TrailGraphSquareLibraryTests: the ways by id with every node's id and
# position, the six tags an edge keeps and no other, and the first hiking
# route's name.
graph_expected='{"scale":1000000,"ways":[{"highway":"path","id":300,"nodes":[[1,47630000,12860000],[2,47631000,12860000]],"tags":{"hikingRoute":"Alpine Route","name":"Local Path","surface":"gravel"}},{"highway":"footway","id":302,"nodes":[[3,47632000,12870000],[4,47632000,12650000]],"tags":{"access":"private","hikingRoute":"E4"}}]}'
run_script "trail-cells inspect reads back the trails a square was built from" \
    "$trail_cells" inspect "$graph_squares/cells/graph1_z10_548_357.cell" --json
if expect_status 0; then
    if [[ "$output" == "$graph_expected" ]]; then
        pass
    else
        fail "the square does not hold the trails" "$output"
    fi
fi

run_script "trail-cells upload plans the trail graph's squares under their own manifest" \
    "$trail_cells" upload "$graph_squares" --environment development --dry-run --against "$cells_work/routes-remote.json"
if expect_status 0 \
    && expect_contains "$output" \
        "iCloud.tappium.com.OpenHikes, development, graph1_manifest: 2 squares to upload, 0 to delete, 0 unchanged." \
        "the plan"; then
    pass
fi

# Trails across the date line, as OpenStreetMap writes them: way 500 steps east
# from 179.5° to −179.5°, way 501 west from −179.5° to 179.5°, and way 502 runs
# from 178° to 179.9° before it steps across. Read the short way, each is filed
# under every square it crosses, the ones no node of it is in among them, and
# none is at Greenwich.
: > "$cells_work/graph-dateline-relations.opl"
cat > "$cells_work/graph-dateline-ways.opl" <<'GRAPH'
w500 Thighway=path Nn500x179.5y0.01,n501x-179.5y0.01
w501 Thighway=path Nn502x-179.5y-0.01,n503x179.5y-0.01
w502 Thighway=path Nn504x178y-16.8,n505x179.9y-16.8,n506x-179.9y-16.8
GRAPH
graph_dateline_squares="$cells_work/graph-dateline"
STUB_OSMIUM_WAYS="$cells_work/graph-dateline-ways.opl" \
    STUB_OSMIUM_RELATIONS="$cells_work/graph-dateline-relations.opl" \
    run_script "trail-cells build-graph files a trail across the date line under every square it crosses, and none at Greenwich" \
    "$trail_cells" build-graph "$cells_work/extract.osm.pbf" --out "$graph_dateline_squares" --world
graph_dateline_expected="$(printf 'graph1_z10_%s.cell\n' 1022_511 1023_511 0_511 1_511 1022_512 1023_512 0_512 1_512 \
    1018_560 1019_560 1020_560 1021_560 1022_560 1023_560 0_560 | LC_ALL=C sort)"
if expect_status 0 && expect_contains "$output" "Filed 3 trails (7 nodes) in 15 squares" "the summary"; then
    graph_dateline_files="$(ls "$graph_dateline_squares/cells" | LC_ALL=C sort)"
    if [[ "$graph_dateline_files" == *graph1_z10_512_* ]]; then
        fail "a trail across the date line was filed at Greenwich" "$graph_dateline_files"
    elif [[ "$graph_dateline_files" != "$graph_dateline_expected" ]]; then
        fail "the squares are not every one the trails cross" "$graph_dateline_files"
    else
        pass
    fi
fi

# A square the step across the line passes through holds the trail whole, as
# a square holds any trail that crosses one of its regions.
run_script "trail-cells build-graph keeps a trail whole in a square its step across the date line reaches" \
    "$trail_cells" inspect "$graph_dateline_squares/cells/graph1_z10_1023_511.cell" --json
if expect_status 0; then
    if [[ "$output" == '{"scale":1000000,"ways":[{"highway":"path","id":500,"nodes":[[500,10000,179500000],[501,10000,-179500000]],"tags":{}}]}' ]]; then
        pass
    else
        fail "the square does not hold the trail across the line" "$output"
    fi
fi

run_script "trail-cells build-graph keeps a trail whole in a square an ordinary step of it crosses" \
    "$trail_cells" inspect "$graph_dateline_squares/cells/graph1_z10_1020_560.cell" --json
if expect_status 0; then
    if [[ "$output" == '{"scale":1000000,"ways":[{"highway":"path","id":502,"nodes":[[504,-16800000,178000000],[505,-16800000,179900000],[506,-16800000,-179900000]],"tags":{}}]}' ]]; then
        pass
    else
        fail "the square does not hold the trail that crosses it" "$output"
    fi
fi

# The trail maker's archive holds every way the trail graph's build would and
# the roads that join them, but a motorway or a road closed to walkers, in
# z12 tiles of one PMTiles archive named for the hour the extract is current
# to. osmium cuts the ways into bands of longitude and streams each into the
# tool; the stub answers every band with the same ways, as it would a way
# across every band's edge, and each is filed once. Way 307 reaches east into
# the next tile, and is in both.
cat > "$cells_work/routing-ways.opl" <<'ROUTING'
n9 Tbarrier=gate x12.86 y47.63
w300 Thighway=path,name=Local%20%Path,surface=gravel Nn1x12.86y47.63,n2x12.86y47.631
w301 Thighway=track,access=private Nn2x12.86y47.631,n3x12.87y47.632
w303 Thighway=residential Nn5x12.86y47.63,n6x12.861y47.63
w305 Thighway=motorway Nn7x12.86y47.63,n8x12.87y47.63
w306 Thighway=primary,foot=no Nn7x12.86y47.63,n8x12.87y47.63
w307 Thighway=service Nn10x12.80y47.63,n11x12.95y47.63
ROUTING
routing_out="$cells_work/routing"
routing_filters="r/route=hiking w/highway=bridleway,cycleway,footway,living_street,path,pedestrian,primary,primary_link,residential,road,secondary,secondary_link,service,steps,tertiary,tertiary_link,track,unclassified,via_ferrata"
STUB_OSMIUM_WAYS="$cells_work/routing-ways.opl" \
    STUB_OSMIUM_RELATIONS="$cells_work/graph-relations.opl" \
    STUB_OSMIUM_TIMESTAMP="2026-11-22T00:00:00Z" \
    run_script "trail-cells build-routing cuts the ways and roads into bands, streams them in, and files each once" \
    "$trail_cells" build-routing "$cells_work/extract.osm.pbf" --out "$routing_out" --world
if expect_status 0 \
    && expect_contains "$calls" \
        "osmium tags-filter $cells_work/extract.osm.pbf $routing_filters -f pbf,add_metadata=false -o $routing_out.work/routing.osm.pbf --overwrite" \
        "the recorded calls" \
    && expect_contains "$calls" \
        "osmium extract $routing_out.work/routing.osm.pbf --config $routing_out.work/bands.json --directory $routing_out.work/bands --overwrite" \
        "the recorded calls" \
    && expect_contains "$calls" \
        "osmium add-locations-to-ways $routing_out.work/bands/band-8.osm.pbf --ignore-missing-nodes -i sparse_mem_array -f opl,add_metadata=false,locations_on_ways=true -o -" \
        "the recorded calls" \
    && expect_contains "$output" "Filed 3 ways (6 nodes)" "the summary" \
    && expect_contains "$output" "in 3 tiles at zoom 12" "the summary" \
    && expect_contains "$output" "Marked complete" "the summary"; then
    routing_record="$(cat "$routing_out/archive-build.json" 2>/dev/null)"
    if [[ "$(grep -c '^osmium add-locations-to-ways ' <<< "$calls")" != 9 ]]; then
        fail "the ways were not streamed a band at a time" "$calls"
    elif [[ ! -f "$routing_out/routing-20261122-00.pmtiles" ]]; then
        fail "the archive is not named for the hour the extract is current to" "$(ls "$routing_out")"
    elif [[ "$routing_record" != *'"complete" : true'* || "$routing_record" != *'"name" : "routing-20261122-00"'* ]]; then
        fail "the build does not say it is the whole world, or under what name" "$routing_record"
    elif [[ -e "$routing_out.work" || -e "$routing_out.spool" ]]; then
        fail "the work files or the spool were left behind"
    else
        pass
    fi
fi

# What the app reads a region out of, through the archive's own directories as
# the tile server reads them: the trail and both roads, by id, and not the
# private track, the motorway or the road closed to walkers.
routing_expected='{"scale":1000000,"ways":[{"highway":"path","id":300,"nodes":[[1,47630000,12860000],[2,47631000,12860000]],"tags":{"hikingRoute":"Alpine Route","name":"Local Path","surface":"gravel"}},{"highway":"residential","id":303,"nodes":[[5,47630000,12860000],[6,47630000,12861000]],"tags":{}},{"highway":"service","id":307,"nodes":[[10,47630000,12800000],[11,47630000,12950000]],"tags":{}}]}'
run_script "trail-cells archive-tile reads back the ways a tile of the trail graph was built from" \
    "$trail_cells" archive-tile "$routing_out/routing-20261122-00.pmtiles" routing1_z12_2194_1430 --json
if expect_status 0; then
    if [[ "$output" == "$routing_expected" ]]; then
        pass
    else
        fail "the tile does not hold the ways" "$output"
    fi
fi

run_script "trail-cells archive-tile finds no tile of the trail graph where no way is" \
    "$trail_cells" archive-tile "$routing_out/routing-20261122-00.pmtiles" routing1_z12_2196_1430
if expect_status 0 && expect_contains "$output" "no tile 12/2196/1430" "the output"; then
    pass
fi

# 6290 is 2194 with a bit the zoom does not have, which would read that tile.
for routing_tile in routing1_z12_-1_1430 routing1_z12_6290_1430 routing1_z12_2194_4096; do
    run_script "trail-cells archive-tile refuses a tile off the trail graph's grid, $routing_tile" \
        "$trail_cells" archive-tile "$routing_out/routing-20261122-00.pmtiles" "$routing_tile"
    if expect_status 2 && expect_contains "$output" "'$routing_tile' is not the name of a square of any set" "the error"; then
        pass
    fi
done

# A band osmium gave up on ends the tool's input like the last band, and the
# tool writes what it had. The script takes it away again, so upload-archive
# never finds a world build missing a band.
STUB_OSMIUM_WAYS="$cells_work/routing-ways.opl" \
    STUB_OSMIUM_RELATIONS="$cells_work/graph-relations.opl" \
    STUB_OSMIUM_TIMESTAMP="2026-11-22T00:00:00Z" STUB_OSMIUM_FAIL_BAND=band-3 \
    run_script "trail-cells build-routing leaves nothing to upload when a band fails" \
    "$trail_cells" build-routing "$cells_work/extract.osm.pbf" --out "$cells_work/routing-failed" --world
if expect_status 1 && expect_contains "$output" "the trail maker's graph was not built" "the error"; then
    if [[ -e "$cells_work/routing-failed/archive-build.json" \
        || -e "$cells_work/routing-failed/routing-20261122-00.pmtiles" ]]; then
        fail "a build missing a band was left to upload" "$(ls "$cells_work/routing-failed")"
    else
        pass
    fi
fi

# A tool that is killed cannot take away its staging and its spool, gigabytes for
# the planet. The script does, and clears what an earlier run left before the
# tool starts. This one stands in for the tool, names them as it does, and
# prints what it found there.
routing_killed="$cells_work/routing-killed"
mkdir -p "$cells_work/killed-tool" "$routing_killed.work/build.spool"
cat > "$cells_work/killed-tool/trail-cells" <<'TOOL'
#!/bin/bash
[[ "$1" != routing-filters ]] || { echo r/route=hiking; exit; }
cat > /dev/null
while [[ "$1" != --out ]]; do shift; done
ls -d "$2"* 2>/dev/null
mkdir -p "$2.spool" "$2.staging-1"
touch "$2.spool/548_357.spool" "$2.staging-1/routing-20261122-00.pmtiles"
kill -9 $$
TOOL
chmod +x "$cells_work/killed-tool/trail-cells"
OPENHIKES_TRAIL_CELLS_BUILD="$cells_work/killed-tool" \
    run_script "trail-cells build-routing leaves nothing of a tool that was killed, nor of an earlier one" \
    "$trail_cells" build-routing "$cells_work/extract.osm.pbf" --out "$routing_killed" --world
if expect_status 1 \
    && expect_contains "$output" "the trail maker's graph was not built" "the error" \
    && expect_absent "$output" "$routing_killed.work/build" "what the tool found"; then
    if [[ -e "$routing_killed" ]] || compgen -G "$routing_killed.work/build*" > /dev/null; then
        fail "the tool's files were left behind" "$(ls -R "$routing_killed"*)"
    else
        pass
    fi
fi

# A failed build leaves an earlier one where it was, and a whole one replaces
# it, archive and record together.
routing_earlier="$cells_work/routing-earlier"
mkdir -p "$routing_earlier"
cp "$routing_out/archive-build.json" "$routing_earlier/archive-build.json"
cp "$routing_out/routing-20261122-00.pmtiles" "$routing_earlier/routing-20261115-00.pmtiles"
STUB_OSMIUM_WAYS="$cells_work/routing-ways.opl" \
    STUB_OSMIUM_RELATIONS="$cells_work/graph-relations.opl" \
    STUB_OSMIUM_TIMESTAMP="2026-11-22T00:00:00Z" STUB_OSMIUM_FAIL_BAND=band-3 \
    run_script "trail-cells build-routing keeps an earlier build when a band fails" \
    "$trail_cells" build-routing "$cells_work/extract.osm.pbf" --out "$routing_earlier" --world
if expect_status 1 && expect_contains "$output" "the trail maker's graph was not built" "the error"; then
    if ! cmp -s "$routing_earlier/routing-20261115-00.pmtiles" "$routing_out/routing-20261122-00.pmtiles" \
        || ! cmp -s "$routing_earlier/archive-build.json" "$routing_out/archive-build.json"; then
        fail "the earlier build was not kept as it was" "$(ls "$routing_earlier")"
    elif [[ -e "$routing_earlier/routing-20261122-00.pmtiles" ]]; then
        fail "the build missing a band was left beside it" "$(ls "$routing_earlier")"
    else
        pass
    fi
fi

STUB_OSMIUM_WAYS="$cells_work/routing-ways.opl" \
    STUB_OSMIUM_RELATIONS="$cells_work/graph-relations.opl" \
    STUB_OSMIUM_TIMESTAMP="2026-11-22T00:00:00Z" \
    run_script "trail-cells build-routing replaces an earlier build once the new one is whole" \
    "$trail_cells" build-routing "$cells_work/extract.osm.pbf" --out "$routing_earlier" --world
if expect_status 0; then
    if [[ -e "$routing_earlier/routing-20261115-00.pmtiles" ]]; then
        fail "the earlier archive was left beside the new one" "$(ls "$routing_earlier")"
    elif ! cmp -s "$routing_earlier/routing-20261122-00.pmtiles" "$routing_out/routing-20261122-00.pmtiles"; then
        fail "the new archive is not the build's" "$(ls "$routing_earlier")"
    elif [[ "$(cat "$routing_earlier/archive-build.json")" != *'"name" : "routing-20261122-00"'* ]]; then
        fail "the record is not the new build's" "$(cat "$routing_earlier/archive-build.json")"
    else
        pass
    fi
fi

# A directory that holds files and no record is not a build to replace, and
# is refused before osmium is asked anything, with its files as they were.
routing_foreign="$cells_work/routing-foreign"
mkdir -p "$routing_foreign"
printf 'not ours' > "$routing_foreign/routing-20261122-00.pmtiles"
STUB_OSMIUM_WAYS="$cells_work/routing-ways.opl" \
    STUB_OSMIUM_RELATIONS="$cells_work/graph-relations.opl" \
    STUB_OSMIUM_TIMESTAMP="2026-11-22T00:00:00Z" \
    run_script "trail-cells build-routing refuses a directory that is not an earlier build, and leaves it as it was" \
    "$trail_cells" build-routing "$cells_work/extract.osm.pbf" --out "$routing_foreign" --world
if expect_status 1 \
    && expect_contains "$output" "is not an earlier archive to replace" "the error" \
    && expect_absent "$calls" "osmium" "the recorded calls"; then
    if [[ "$(cat "$routing_foreign/routing-20261122-00.pmtiles" 2>/dev/null)" == "not ours" ]]; then
        pass
    else
        fail "the file in the directory was changed" "$(ls "$routing_foreign")"
    fi
fi

STUB_OSMIUM_WAYS="$cells_work/routing-ways.opl" \
    STUB_OSMIUM_RELATIONS="$cells_work/graph-relations.opl" \
    STUB_OSMIUM_TIMESTAMP="2026-11-22T00:00:00Z" \
    run_script "trail-cells build-routing says a region is not the world" \
    "$trail_cells" build-routing "$cells_work/extract.osm.pbf" --out "$cells_work/routing-region"
if expect_status 0 && expect_contains "$output" "Not marked complete" "the summary"; then
    pass
fi

# The app reads a tile the archive does not hold as ground with no ways on it,
# so a regional build would blank every road outside its region.
run_script "trail-cells upload-archive refuses a routing build that is not the whole world, before sending anything" \
    "$trail_cells" upload-archive "$cells_work/routing-region"
if expect_status 1 \
    && expect_contains "$output" "routing-20261122-00 is not the whole world" "the error" \
    && expect_absent "$calls" "curl" "the requests"; then
    pass
fi

# The digest is what an upload compares, so the same extract has to give the
# same squares, or every refresh would send the whole world again.
run_script "trail-cells build files the same extract into the same squares, and says a region is not the world" \
    "$trail_cells" build "$cells_work/extract.osm.pbf" --out "$cells_work/region"
if expect_status 0 \
    && expect_contains "$output" "Not marked complete" "the summary" \
    && expect_contains "$(cat "$cells_work/region/manifest.json")" '"complete" : false' "the manifest"; then
    if diff <(grep '"digest"' "$cells_squares/manifest.json") <(grep '"digest"' "$cells_work/region/manifest.json") \
        >/dev/null \
        && cmp -s "$cells_squares/cells/trails1_550_771.cell" "$cells_work/region/cells/trails1_550_771.cell"; then
        pass
    else
        fail "a second build of the same extract wrote different squares"
    fi
fi

mkdir -p "$cells_work/not-a-build"
echo "somebody's notes" > "$cells_work/not-a-build/notes.txt"
run_script "trail-cells build refuses a directory that holds something else before osmium runs, and leaves it alone" \
    "$trail_cells" build "$cells_work/extract.osm.pbf" --out "$cells_work/not-a-build"
if expect_status 1 && expect_contains "$output" "not an earlier build" "the error" \
    && expect_absent "$calls" "osmium" "the recorded calls"; then
    if [[ "$(ls "$cells_work/not-a-build")" == "notes.txt" ]]; then
        pass
    else
        fail "the directory was written into" "$(ls "$cells_work/not-a-build")"
    fi
fi

run_script "trail-cells' tool refuses that directory too" \
    "$OPENHIKES_TRAIL_CELLS_BUILD/trail-cells" build --relations "$cells_work/relations.opl" \
    --ways "$cells_work/ways.opl" --out "$cells_work/not-a-build"
if expect_status 1 && expect_contains "$output" "not an earlier build" "the error"; then
    if [[ "$(ls "$cells_work/not-a-build")" == "notes.txt" ]]; then
        pass
    else
        fail "the directory was written into" "$(ls "$cells_work/not-a-build")"
    fi
fi

# A build that fails as it writes leaves the earlier one in --out whole, with
# nothing beside it, and the next build replaces that one. Each of the four
# kinds, over a copy of its build above. The limit no square is under is what
# fails the write.
for replace_case in \
    "build:$cells_squares:manifest.json:relations.opl:ways.opl" \
    "build-routes:$routes_squares:routes-manifest.json:routes-relations.opl:ways.opl" \
    "build-places:$places_squares:places-manifest.json:place-relations.opl:place-ways.opl" \
    "build-graph:$graph_squares:graph-manifest.json:graph-relations.opl:graph-ways.opl"; do
    IFS=: read -r replace_command replace_from replace_manifest replace_relations replace_ways <<< "$replace_case"
    replace_parent="$cells_work/replace-$replace_command"
    replace_out="$replace_parent/squares"
    mkdir -p "$replace_parent"
    cp -R "$replace_from" "$replace_out"
    # A square the next build does not write, and a manifest it would not
    # write alike, even in the same second.
    printf 'old' > "$replace_out/cells/old.cell"
    printf '\n' >> "$replace_out/$replace_manifest"
    cp -R "$replace_out" "$replace_parent/before"

    OPENHIKES_TRAIL_CELLS_MAXIMUM_BYTES=1 \
        STUB_OSMIUM_NODES="$cells_work/place-nodes.opl" \
        STUB_OSMIUM_RELATIONS="$cells_work/$replace_relations" \
        STUB_OSMIUM_WAYS="$cells_work/$replace_ways" \
        run_script "trail-cells $replace_command keeps the earlier build when one fails as it writes" \
        "$trail_cells" "$replace_command" "$cells_work/extract.osm.pbf" --out "$replace_out" --world
    if expect_status 1 && expect_contains "$output" "past what one asset upload takes" "the error"; then
        if ! diff -r "$replace_parent/before" "$replace_out" >/dev/null; then
            fail "the earlier build was not kept as it was" "$(ls -R "$replace_out")"
        elif [[ "$(ls "$replace_parent")" != $'before\nsquares\nsquares.work' ]]; then
            fail "the failed build left more than its working files" "$(ls "$replace_parent")"
        else
            pass
        fi
    fi

    STUB_OSMIUM_NODES="$cells_work/place-nodes.opl" \
        STUB_OSMIUM_RELATIONS="$cells_work/$replace_relations" \
        STUB_OSMIUM_WAYS="$cells_work/$replace_ways" \
        run_script "trail-cells $replace_command replaces the earlier build once the new one is whole" \
        "$trail_cells" "$replace_command" "$cells_work/extract.osm.pbf" --out "$replace_out" --world
    if expect_status 0; then
        if ! diff -r "$replace_from/cells" "$replace_out/cells" >/dev/null; then
            fail "the squares are not the new build's" "$(ls "$replace_out/cells")"
        elif [[ "$(ls "$replace_out")" != "cells"$'\n'"$replace_manifest" ]]; then
            fail "the output is not one build" "$(ls "$replace_out")"
        elif cmp -s "$replace_parent/before/$replace_manifest" "$replace_out/$replace_manifest"; then
            fail "the manifest is the earlier build's"
        elif [[ "$(ls "$replace_parent")" != $'before\nsquares' ]]; then
            fail "the build left something beside it" "$(ls "$replace_parent")"
        else
            pass
        fi
    fi
done

# Squares that cannot be moved, which is found out only once the manifest has
# been: it goes back beside them.
replace_locked="$cells_work/replace-locked"
mkdir -p "$replace_locked"
cp -R "$cells_squares" "$replace_locked/squares"
printf '\n' >> "$replace_locked/squares/manifest.json"
cp -R "$replace_locked/squares" "$replace_locked/before"
chmod 555 "$replace_locked/squares/cells"
run_script "trail-cells build puts the earlier build back when it cannot be replaced" \
    "$trail_cells" build "$cells_work/extract.osm.pbf" --out "$replace_locked/squares" --world
chmod 755 "$replace_locked/squares/cells"
if expect_status 1; then
    if ! diff -r "$replace_locked/before" "$replace_locked/squares" >/dev/null; then
        fail "the earlier build was not put back" "$(ls -R "$replace_locked/squares")"
    elif [[ "$(ls "$replace_locked")" != $'before\nsquares\nsquares.work' ]]; then
        fail "the failed build left more than its working files" "$(ls "$replace_locked")"
    else
        pass
    fi
fi

# What osmium writes when it is not asked for positions. Filing it would be a
# build with no routes in it that reports nothing wrong.
STUB_OSMIUM_NO_POSITIONS=1 run_script "trail-cells build refuses ways that carry no positions" \
    "$trail_cells" build "$cells_work/extract.osm.pbf" --out "$cells_work/no-positions"
if expect_status 1 && expect_contains "$output" "carries its nodes' positions" "the error"; then
    if [[ -e "$cells_work/no-positions/manifest.json" ]]; then
        fail "a build with no routes was written anyway"
    else
        pass
    fi
fi

mv "$stub_bin/osmium" "$stub_bin/osmium.away"
run_script "trail-cells build says how to get osmium when it is not installed" \
    "$trail_cells" build "$cells_work/extract.osm.pbf" --out "$cells_work/no-osmium"
mv "$stub_bin/osmium.away" "$stub_bin/osmium"
if expect_status 1 && expect_contains "$output" "brew install osmium-tool" "the error"; then
    pass
fi

for build_command in build build-routes build-places build-graph; do
    run_script "trail-cells $build_command needs an extract" \
        "$trail_cells" "$build_command" --out "$cells_work/none"
    if expect_status 2 \
        && expect_contains "$output" "$build_command needs an OpenStreetMap extract" "the error" \
        && expect_absent "$calls" "osmium" "the recorded calls"; then
        pass
    fi
done

run_script "trail-cells build says when the extract is not there" \
    "$trail_cells" build "$cells_work/missing.osm.pbf"
if expect_status 1 && expect_contains "$output" "there is no file" "the error" \
    && expect_absent "$calls" "osmium" "the recorded calls"; then
    pass
fi

run_script "trail-cells build rejects an option it does not understand" \
    "$trail_cells" build "$cells_work/extract.osm.pbf" --planet
if expect_status 2 && expect_contains "$output" "unknown option '--planet'" "the error" \
    && expect_absent "$calls" "osmium" "the recorded calls"; then
    pass
fi

# Each of the three sets the app reads from the tile server is packed out of
# its build into one PMTiles archive, a square a tile, named for the set and
# the hour the extract is current to. Every square reads back out of it,
# through the archive's own directories as the tile server reads them, as the
# very file the build wrote: archive-tile prints it as inspect prints the file.
for pack_case in "trails:$cells_squares:11 to 11" "routes:$routes_squares:7 to 11" "places:$places_squares:9 to 9"; do
    IFS=: read -r pack_list pack_build pack_zooms <<< "$pack_case"
    pack_archive="$pack_build.archive/$pack_list-20261112-21.pmtiles"
    run_script "trail-cells pack packs the $pack_list squares into one archive named for the set and the hour" \
        "$trail_cells" pack "$pack_build"
    if expect_status 0 \
        && expect_contains "$output" "Packed $(ls "$pack_build/cells" | wc -l | tr -d ' ') squares of the $pack_list" \
            "the summary" \
        && expect_contains "$output" "at zoom $pack_zooms." "the summary" \
        && expect_contains "$output" "Every tile read back as its square's file." "the summary" \
        && expect_contains "$output" "Next, Scripts/trail-cells.sh upload-archive $pack_build.archive" "the output"; then
        pack_record="$(cat "$pack_build.archive/archive-build.json" 2>/dev/null)"
        if [[ ! -f "$pack_archive" ]]; then
            fail "the archive is not named for the set and the hour" "$(ls "$pack_build.archive")"
        elif [[ "$pack_record" != *'"complete" : true'* || "$pack_record" != *"\"list\" : \"$pack_list\""* \
            || "$pack_record" != *"\"name\" : \"$pack_list-20261112-21\""* \
            || "$pack_record" != *"\"zoom\" : ${pack_zooms##* }"* ]]; then
            fail "the pack does not say what it is" "$pack_record"
        elif compgen -G "$pack_build.archive.staging*" > /dev/null; then
            fail "the staging directory was left behind"
        else
            pass
        fi
    fi

    pack_unread=""
    for pack_file in "$pack_build"/cells/*.cell; do
        pack_square="$(basename "$pack_file" .cell)"
        run_script "trail-cells archive-tile reads $pack_square back" \
            "$trail_cells" archive-tile "$pack_archive" "$pack_square" --json
        pack_tile="$output"
        run_script "trail-cells inspect reads $pack_square" "$trail_cells" inspect "$pack_file" --json
        [[ "$pack_tile" == "$output" && -n "$output" ]] || pack_unread+="$pack_square "
    done
    current="trail-cells archive-tile reads every $pack_list square back as the file the build wrote"
    if [[ -z "$pack_unread" ]]; then
        pass
    else
        fail "these squares do not read back as their files" "$pack_unread"
    fi
done

run_script "trail-cells archive-tile finds no tile where no square is" \
    "$trail_cells" archive-tile "$cells_squares.archive/trails-20261112-21.pmtiles" trails1_0_0
if expect_status 0 && expect_contains "$output" "no tile 11/0/0" "the output"; then
    pass
fi

run_script "trail-cells archive-tile refuses a square of a set at a zoom the archive does not hold" \
    "$trail_cells" archive-tile "$cells_squares.archive/trails-20261112-21.pmtiles" places1_100_200
if expect_status 2 \
    && expect_contains "$output" "places1_100_200 is a places square, at zoom 9, and the archive holds zoom 11 to 11" \
        "the error"; then
    pass
fi

run_script "trail-cells archive-tile refuses a name that is no square" \
    "$trail_cells" archive-tile "$cells_squares.archive/trails-20261112-21.pmtiles" trails1_720_0
if expect_status 2 && expect_contains "$output" "'trails1_720_0' is not the name of a square of any set" "the error"; then
    pass
fi

# The app reads a square the archive does not hold as ground with nothing on
# it, so a region packed would answer "nothing here" for the rest of the world.
run_script "trail-cells pack refuses a build that is not the whole world, and writes nothing" \
    "$trail_cells" pack "$cells_work/region"
if expect_status 1 && expect_contains "$output" "region is not the whole world" "the error"; then
    if [[ -e "$cells_work/region.archive" ]] || compgen -G "$cells_work/region.archive.staging*" > /dev/null; then
        fail "something was written for a build that is not the world" "$(ls "$cells_work")"
    else
        pass
    fi
fi

run_script "trail-cells pack refuses the trail graph's squares, which the app reads from the trail maker's archive" \
    "$trail_cells" pack "$graph_squares"
if expect_status 1 && expect_contains "$output" "the trail maker's archive, which build-routing builds" "the error" \
    && [[ ! -e "$graph_squares.archive" ]]; then
    pass
fi

run_script "trail-cells pack refuses a name that is not its set's" \
    "$trail_cells" pack "$cells_squares" --out "$cells_work/misnamed" --name routes-20261112-21
if expect_status 1 \
    && expect_contains "$output" "'routes-20261112-21' is not a name the app asks the tile server for: \`trails\`" \
        "the error" \
    && [[ ! -e "$cells_work/misnamed" ]]; then
    pass
fi

# The layer's build with its kind taken off reads as the day hikes', and lists
# squares the day hikes' archive has no tile for.
mkdir -p "$cells_work/stray-squares"
sed 's/"kind" : "routes",//' "$routes_squares/routes-manifest.json" > "$cells_work/stray-squares/manifest.json"
run_script "trail-cells pack refuses a build that lists another set's square" \
    "$trail_cells" pack "$cells_work/stray-squares"
if expect_status 1 && expect_contains "$output" "which is not one of the trails squares" "the error"; then
    pass
fi

run_script "trail-cells pack refuses a directory that holds something else, and leaves it alone" \
    "$trail_cells" pack "$cells_squares" --out "$cells_work/not-a-build"
if expect_status 1 && expect_contains "$output" "is not an earlier pack to replace" "the error"; then
    if [[ "$(ls "$cells_work/not-a-build")" != "notes.txt" ]]; then
        fail "the directory was written into" "$(ls "$cells_work/not-a-build")"
    elif compgen -G "$cells_work/not-a-build.staging*" > /dev/null; then
        fail "the staging directory was left behind"
    else
        pass
    fi
fi

# The staging directory is made beside the output under a name of its own, so
# a build that happens to sit where a name taken from the output would put it
# is packed, not deleted.
cp -R "$cells_squares" "$cells_work/beside.staging"
run_script "trail-cells pack leaves alone a build named as the output's staging directory would be" \
    "$trail_cells" pack "$cells_work/beside.staging" --out "$cells_work/beside"
if expect_status 0; then
    if [[ ! -f "$cells_work/beside.staging/manifest.json" ]] \
        || [[ "$(ls "$cells_work/beside.staging/cells" | wc -l)" != "$(ls "$cells_squares/cells" | wc -l)" ]]; then
        fail "the build was deleted" "$(ls -R "$cells_work/beside.staging" 2>&1 | head -5)"
    elif [[ ! -f "$cells_work/beside/trails-20261112-21.pmtiles" ]]; then
        fail "nothing was packed" "$(ls "$cells_work/beside")"
    elif compgen -G "$cells_work/beside.staging-*" > /dev/null; then
        fail "the staging directory was left behind"
    else
        pass
    fi
fi

# A pack replaces an earlier one, archive and record together, and the record
# names the archive that is there.
run_script "trail-cells pack names an archive as it is told" \
    "$trail_cells" pack "$cells_squares" --out "$cells_work/repacked" --name trails-20261105-00
if expect_status 0 && [[ -f "$cells_work/repacked/trails-20261105-00.pmtiles" ]]; then
    pass
fi
run_script "trail-cells pack replaces an earlier pack once the new one reads back" \
    "$trail_cells" pack "$cells_squares" --out "$cells_work/repacked"
if expect_status 0; then
    if [[ "$(ls "$cells_work/repacked" | tr '\n' ' ')" != "archive-build.json trails-20261112-21.pmtiles " ]]; then
        fail "the earlier archive was left beside the new one" "$(ls "$cells_work/repacked")"
    elif ! cmp -s "$cells_work/repacked/trails-20261112-21.pmtiles" "$cells_squares.archive/trails-20261112-21.pmtiles"; then
        fail "a second pack of the same build is not the same archive"
    elif [[ "$(cat "$cells_work/repacked/archive-build.json")" != *'"name" : "trails-20261112-21"'* ]]; then
        fail "the record is not the new pack's" "$(cat "$cells_work/repacked/archive-build.json")"
    else
        pass
    fi
fi

# A pack stopped part of the way, here by an archive that cannot be deleted,
# leaves no record: upload-archive goes by the record, so one left behind
# would name an archive that is gone or half replaced.
cp -R "$cells_squares.archive" "$cells_work/stopped"
mkdir "$cells_work/stopped/a-stuck.pmtiles"
: > "$cells_work/stopped/a-stuck.pmtiles/file"
chmod 555 "$cells_work/stopped/a-stuck.pmtiles"
run_script "trail-cells pack leaves no record when it is stopped while replacing an earlier pack" \
    "$trail_cells" pack "$cells_squares" --out "$cells_work/stopped"
chmod 755 "$cells_work/stopped/a-stuck.pmtiles"
if expect_status 1; then
    if [[ ! -e "$cells_work/stopped/a-stuck.pmtiles/file" ]]; then
        fail "the pack was not stopped where it was meant to be" "$(ls "$cells_work/stopped")"
    elif [[ -e "$cells_work/stopped/archive-build.json" ]]; then
        fail "a record was left for upload-archive to go by" "$(ls "$cells_work/stopped")"
    else
        pass
    fi
fi

# Nor does it go on past a record it cannot delete, which would then vouch for
# an archive it is not of.
cp -R "$cells_squares.archive" "$cells_work/locked"
mv "$cells_work/locked/trails-20261112-21.pmtiles" "$cells_work/locked/trails-20261105-00.pmtiles"
chflags uchg "$cells_work/locked/archive-build.json"
run_script "trail-cells pack leaves an earlier pack as it was when its record cannot be deleted" \
    "$trail_cells" pack "$cells_squares" --out "$cells_work/locked"
chflags nouchg "$cells_work/locked/archive-build.json"
if expect_status 1; then
    if [[ "$(ls "$cells_work/locked" | tr '\n' ' ')" == "archive-build.json trails-20261105-00.pmtiles " ]]; then
        pass
    else
        fail "the earlier archive was replaced under its record" "$(ls "$cells_work/locked")"
    fi
fi

# The planet is kept current from OpenStreetMap's published changes, because
# the volunteers who serve it asked that it not be downloaded again for each
# refresh. A pass that says more are waiting is followed by another, and any
# other answer ends the command.
cells_planet="$cells_work/planet.osm.pbf"
printf 'planet' > "$cells_planet"
STUB_PYOSMIUM_STATUSES="1 1 0" \
    run_script "trail-cells update-planet applies the changes again while more are waiting, then says how current the planet is" \
    "$trail_cells" update-planet "$cells_planet"
if expect_status 0 \
    && expect_contains "$calls" "pyosmium-up-to-date -v --size 4096 $cells_planet" "the recorded calls" \
    && expect_contains "$output" "$cells_planet is current to 2026-11-12T21:23:05Z." "the output"; then
    if [[ "$(grep -c '^pyosmium-up-to-date ' <<< "$calls")" != 3 ]]; then
        fail "the changes were not applied in three passes" "$calls"
    else
        pass
    fi
fi

STUB_PYOSMIUM_STATUSES="1 3" \
    run_script "trail-cells update-planet stops at a pass that fails, and hands on the size it was given" \
    "$trail_cells" update-planet "$cells_planet" --size 1024
if expect_status 1 \
    && expect_contains "$calls" "pyosmium-up-to-date -v --size 1024 $cells_planet" "the recorded calls" \
    && expect_contains "$output" "stopped with status 3" "the error"; then
    if [[ "$(grep -c '^pyosmium-up-to-date ' <<< "$calls")" != 2 ]]; then
        fail "a pass ran after the one that failed" "$calls"
    else
        pass
    fi
fi

# A pass that fills the disk has downloaded its changes for nothing, so the
# room for the new copy is checked before the first one is asked for.
cat > "$stub_bin/df" <<'STUB'
#!/usr/bin/env bash
printf 'Filesystem 1024-blocks Used Available Capacity Mounted on\n'
printf '/dev/disk3s5 1000 999 1 100%% /\n'
STUB
chmod +x "$stub_bin/df"
run_script "trail-cells update-planet asks for no changes while there is no room beside the planet for its new copy" \
    "$trail_cells" update-planet "$cells_planet"
rm "$stub_bin/df"
if expect_status 1 && expect_contains "$output" "there is no room beside $cells_planet" "the error" \
    && expect_absent "$calls" "pyosmium-up-to-date" "the recorded calls"; then
    pass
fi

mv "$stub_bin/pyosmium-up-to-date" "$stub_bin/pyosmium-up-to-date.away"
run_script "trail-cells update-planet says how to get pyosmium when it is not installed" \
    "$trail_cells" update-planet "$cells_planet"
mv "$stub_bin/pyosmium-up-to-date.away" "$stub_bin/pyosmium-up-to-date"
if expect_status 1 && expect_contains "$output" "pipx install osmium" "the error"; then
    pass
fi

run_script "trail-cells update-planet says where a first planet comes from when there is none" \
    "$trail_cells" update-planet "$cells_work/missing-planet.osm.pbf"
if expect_status 1 && expect_contains "$output" "there is no file" "the error" \
    && expect_contains "$output" "wiki.openstreetmap.org/wiki/Planet.osm" "the error" \
    && expect_absent "$calls" "pyosmium-up-to-date" "the recorded calls"; then
    pass
fi

run_script "trail-cells update-planet takes its size in whole megabytes" \
    "$trail_cells" update-planet "$cells_planet" --size 1GB
if expect_status 2 && expect_contains "$output" "whole number of megabytes" "the error" \
    && expect_absent "$calls" "pyosmium-up-to-date" "the recorded calls"; then
    pass
fi

# An upload is planned against what the database holds. Here that is read from
# a file, because nothing in this suite may reach CloudKit: one square as the
# build has it, and one the build no longer has.
cells_digest="$(grep -B 1 '"name" : "trails1_550_771"' "$cells_squares/manifest.json" \
    | sed -n 's/.*"digest" : "\(.*\)".*/\1/p')"
cat > "$cells_work/remote.json" <<EOF
{
  "manifestExists": true,
  "complete": true,
  "listed": ["trails1_550_771", "trails1_10_10"],
  "digests": { "trails1_550_771": "$cells_digest", "trails1_10_10": "0000" }
}
EOF

run_script "trail-cells upload plans to send what changed, delete what is gone and skip the rest" \
    "$trail_cells" upload "$cells_squares" --environment development --dry-run --against "$cells_work/remote.json"
if expect_status 0 \
    && expect_contains "$output" \
        "iCloud.tappium.com.OpenHikes, development, trails1_manifest: 1 squares to upload, 1 to delete, 1 unchanged." \
        "the plan" \
    && expect_absent "$output" "no longer the whole world" "the plan of a world refreshed with a world" \
    && expect_contains "$output" "nothing was changed" "the output"; then
    pass
fi

# A tool from before there were two sets would take the layer's build for the
# day hikes' and list the layer's squares under the day hikes' manifest. The
# next upload of the day hikes leaves those records alone rather than delete
# a square of the layer's for every one it does not have.
cat > "$cells_work/remote-mixed.json" <<EOF
{
  "manifestExists": true,
  "complete": true,
  "listed": ["trails1_550_771", "routes1_z14_550_771", "routes1_z7_34_48"],
  "digests": { "trails1_550_771": "$cells_digest", "routes1_z14_550_771": "0000", "routes1_z7_34_48": "0000" }
}
EOF
run_script "trail-cells upload leaves alone the other set's squares that a manifest lists" \
    "$trail_cells" upload "$cells_squares" --environment development --dry-run --against "$cells_work/remote-mixed.json"
if expect_status 0 \
    && expect_contains "$output" "Leaving alone 2 records trails1_manifest lists that are not its squares." "the plan" \
    && expect_contains "$output" ", trails1_manifest: 1 squares to upload, 0 to delete, 1 unchanged." "the plan"; then
    pass
fi

# A build whose manifest names the other set's squares is not uploaded under
# this one's: here the layer's build, with its kind taken off.
mkdir -p "$cells_work/routes-as-trails"
sed 's/"kind" : "routes",//' "$routes_squares/routes-manifest.json" > "$cells_work/routes-as-trails/manifest.json"
run_script "trail-cells upload refuses a build that lists another set's squares" \
    "$trail_cells" upload "$cells_work/routes-as-trails" --environment development --dry-run \
    --against "$cells_work/remote.json"
if expect_status 1 && expect_contains "$output" "which is not one of the squares under trails1_manifest" "the error"; then
    pass
fi

# A region refreshed against a database that holds the world would delete
# everywhere else, and send every search back to Overpass.
run_script "trail-cells upload refuses to put a region where the whole world is" \
    "$trail_cells" upload "$cells_work/region" --environment production --dry-run --against "$cells_work/remote.json"
if expect_status 1 && expect_contains "$output" "--replace-world" "the error" \
    && expect_contains "$output" "send every search back to Overpass" "the error"; then
    pass
fi

run_script "trail-cells upload replaces the world with a region when it is told that is meant" \
    "$trail_cells" upload "$cells_work/region" --environment production --dry-run --replace-world \
    --against "$cells_work/remote.json"
if expect_status 0 && expect_contains "$output" ", production, trails1_manifest: 1 squares to upload, 1 to delete" "the plan" \
    && expect_contains "$output" "Before any square is touched" "the plan"; then
    pass
fi

# The flag has to go before the first delete does, or a phone that searches
# meanwhile keeps the gap for thirty days as a place with no trails. The
# database already holds both of the region's squares, so the manifest's list
# gains no name, and it has to be written first all the same.
cells_far_digest="$(grep -B 1 '"name" : "trails1_544_776"' "$cells_work/region/manifest.json" \
    | sed -n 's/.*"digest" : "\(.*\)".*/\1/p')"
cat > "$cells_work/remote-world.json" <<EOF
{
  "manifestExists": true,
  "complete": true,
  "listed": ["trails1_544_776", "trails1_550_771", "trails1_10_10"],
  "digests": { "trails1_544_776": "$cells_far_digest", "trails1_550_771": "$cells_digest", "trails1_10_10": "0000" }
}
EOF
run_script "trail-cells upload stops calling the squares the whole world before it deletes one, with no name to list" \
    "$trail_cells" upload "$cells_work/region" --environment production --dry-run --replace-world \
    --against "$cells_work/remote-world.json"
if expect_status 0 && expect_contains "$output" ", production, trails1_manifest: 0 squares to upload, 1 to delete, 2 unchanged." \
    "the plan" \
    && expect_contains "$output" "Before any square is touched" "the plan"; then
    pass
fi

run_script "trail-cells upload needs to be told which environment" \
    "$trail_cells" upload "$cells_squares" --dry-run --against "$cells_work/remote.json"
if expect_status 2 && expect_contains "$output" "--environment is required" "the error"; then
    pass
fi

run_script "trail-cells upload takes development or production and nothing else" \
    "$trail_cells" upload "$cells_squares" --environment staging --dry-run --against "$cells_work/remote.json"
if expect_status 2 && expect_contains "$output" "development or production" "the error"; then
    pass
fi

run_script "trail-cells upload only plans against a saved state" \
    "$trail_cells" upload "$cells_squares" --environment development --against "$cells_work/remote.json"
if expect_status 2 && expect_contains "$output" "--against only plans" "the error"; then
    pass
fi

run_script "trail-cells upload says where the key comes from when it has none" \
    env -u OPENHIKES_CLOUDKIT_KEY_ID -u OPENHIKES_CLOUDKIT_KEY_FILE \
    "$trail_cells" upload "$cells_squares" --environment development --dry-run
if expect_status 2 && expect_contains "$output" "OPENHIKES_CLOUDKIT_KEY_ID" "the error"; then
    pass
fi

# Each environment has keys of its own in the Console, so each may be named
# apart. With only development's set, an upload to production has no key, and
# says which name it looked for.
run_script "trail-cells upload reads an environment's own key, and not another environment's" \
    env -u OPENHIKES_CLOUDKIT_KEY_ID -u OPENHIKES_CLOUDKIT_KEY_FILE \
    OPENHIKES_CLOUDKIT_KEY_ID_DEVELOPMENT=dev-key OPENHIKES_CLOUDKIT_KEY_FILE_DEVELOPMENT="$cells_work/none.pem" \
    "$trail_cells" upload "$cells_squares" --environment production --dry-run
if expect_status 2 && expect_contains "$output" "OPENHIKES_CLOUDKIT_KEY_ID_PRODUCTION" "the error"; then
    pass
fi

run_script "trail-cells upload does not take a container: it is the app's" \
    "$trail_cells" upload "$cells_squares" --environment development --container iCloud.example --dry-run
if expect_status 2 && expect_contains "$output" "the container is the app's own" "the error"; then
    pass
fi

# prune takes a set out of the public database once no installed build reads
# it there, in an order a stopped prune can carry on from: the manifest says
# the squares are not the whole world before any square goes, so those builds
# ask Overpass instead, and the manifest, the only list of the squares, goes
# last. Planned here against saved states, as upload's are. The manifest lists
# a square that has no record, which there is nothing to delete of, and one of
# the layer's, which is left alone.
cat > "$cells_work/prune-remote.json" <<'EOF'
{
  "manifestExists": true,
  "complete": true,
  "listed": ["trails1_550_771", "trails1_10_10", "trails1_11_11", "routes1_z7_34_48"],
  "digests": { "trails1_550_771": "aaaa", "trails1_10_10": "0000", "routes1_z7_34_48": "0000" }
}
EOF
run_script "trail-cells prune marks the manifest, then deletes the squares it lists, then the manifest" \
    "$trail_cells" prune trails --environment production --dry-run --against "$cells_work/prune-remote.json"
if expect_status 0 \
    && expect_contains "$output" \
        "iCloud.tappium.com.OpenHikes, production, trails1_manifest: 2 squares to delete, then the manifest." "the plan" \
    && expect_contains "$output" "Leaving alone 1 records trails1_manifest lists that are not its squares." "the plan" \
    && expect_contains "$output" "Before any square is deleted, the manifest is made to say the squares are no longer \
the whole world, so the builds that read them send every search back to Overpass." "the plan" \
    && expect_contains "$output" "Dry run: nothing was changed." "the output"; then
    pass
fi

# A prune that stopped after the first step finds the manifest saying so, and
# goes on with the squares still there.
sed 's/"complete": true/"complete": false/' "$cells_work/prune-remote.json" > "$cells_work/prune-resumed.json"
run_script "trail-cells prune carries on from a manifest that already says the squares are not the world" \
    "$trail_cells" prune trails --environment development --dry-run --against "$cells_work/prune-resumed.json"
if expect_status 0 \
    && expect_contains "$output" "The manifest already says the squares are not the whole world." "the plan" \
    && expect_absent "$output" "Before any square is deleted" "the plan"; then
    pass
fi

printf '%s\n' '{ "manifestExists": false, "complete": false, "listed": [], "digests": {} }' \
    > "$cells_work/prune-gone.json"
run_script "trail-cells prune finds nothing to delete where there is no manifest" \
    "$trail_cells" prune places --environment development --dry-run --against "$cells_work/prune-gone.json"
if expect_status 0 \
    && expect_contains "$output" "places1_manifest: there is no manifest, so no list of squares to delete" "the output"; then
    pass
fi

cat > "$cells_work/prune-routes.json" <<'EOF'
{
  "manifestExists": true,
  "complete": true,
  "listed": ["routes1_z7_34_48", "routes1_z14_550_771"],
  "digests": { "routes1_z7_34_48": "0000", "routes1_z14_550_771": "0000" }
}
EOF
run_script "trail-cells prune takes each set's squares under its own manifest" \
    "$trail_cells" prune routes --environment development --dry-run --against "$cells_work/prune-routes.json"
if expect_status 0 \
    && expect_contains "$output" ", development, routes1_manifest: 2 squares to delete, then the manifest." "the plan" \
    && expect_contains "$output" "leave the hiking-routes layer drawing nothing" "the plan"; then
    pass
fi

run_script "trail-cells prune takes one of the sets and nothing else" \
    "$trail_cells" prune hikes --environment development --dry-run --against "$cells_work/prune-remote.json"
if expect_status 2 && expect_contains "$output" "'hikes' is not a set of squares: graph, places, routes, trails." \
    "the error"; then
    pass
fi

run_script "trail-cells prune only plans against a saved state" \
    "$trail_cells" prune trails --environment development --against "$cells_work/prune-remote.json"
if expect_status 2 && expect_contains "$output" "--against only plans" "the error"; then
    pass
fi

run_script "trail-cells prune says where the key comes from when it has none" \
    env -u OPENHIKES_CLOUDKIT_KEY_ID -u OPENHIKES_CLOUDKIT_KEY_FILE \
    "$trail_cells" prune trails --environment production --dry-run
if expect_status 2 && expect_contains "$output" "OPENHIKES_CLOUDKIT_KEY_ID_PRODUCTION" "the error"; then
    pass
fi

# CloudKit refuses a slightly wrong signature with no word about which part, so
# what the tool signs is checked by openssl, against the public half of a key
# made for this case, over the message Apple's reference spells: the date, the
# body's SHA-256 in base64, and the path.
cells_key="$cells_work/server-key.pem"
openssl ecparam -name prime256v1 -genkey -noout -out "$cells_key" 2>/dev/null
openssl ec -in "$cells_key" -pubout -out "$cells_work/server-key.pub" 2>/dev/null
printf '{"records":[{"recordName":"trails1_manifest"}]}' > "$cells_work/body.json"
cells_subpath="/database/1/iCloud.example/development/public/records/lookup"
cells_date="2026-01-25T22:15:43Z"
run_script "trail-cells signs a request the way CloudKit Web Services verifies one" \
    "$trail_cells" sign --key-id key-1 --key-file "$cells_key" --subpath "$cells_subpath" \
    --date "$cells_date" --body-file "$cells_work/body.json"
if expect_status 0 \
    && expect_contains "$output" "X-Apple-CloudKit-Request-KeyID: key-1" "the headers" \
    && expect_contains "$output" "X-Apple-CloudKit-Request-ISO8601Date: $cells_date" "the headers"; then
    printf '%s\n' "$output" | sed -n 's/^X-Apple-CloudKit-Request-SignatureV1: //p' | base64 -D \
        > "$cells_work/signature.der"
    printf '%s:%s:%s' "$cells_date" "$(openssl dgst -sha256 -binary "$cells_work/body.json" | base64)" \
        "$cells_subpath" > "$cells_work/message.txt"
    if openssl dgst -sha256 -verify "$cells_work/server-key.pub" -signature "$cells_work/signature.der" \
        "$cells_work/message.txt" >/dev/null 2>&1; then
        pass
    else
        fail "openssl does not verify the signature over the message the reference describes" "$output"
    fi
fi

run_script "trail-cells cell names the square a point is in" "$trail_cells" cell 47.715 18.94
if expect_status 0; then
    if [[ "$output" == "trails1_550_795" ]]; then
        pass
    else
        fail "the square is not the one that holds the point" "$output"
    fi
fi

run_script "trail-cells cell rejects a latitude that is not one" "$trail_cells" cell 91 0
if expect_status 2 && expect_contains "$output" "not a latitude and a longitude" "the error"; then
    pass
fi

run_script "trail-cells inspect refuses a file that is not a square" \
    "$trail_cells" inspect "$cells_work/ways.opl"
if expect_status 1 && expect_contains "$output" "error:" "the output"; then
    pass
fi

run_script "trail-cells rejects a command it does not have" "$trail_cells" deploy
if expect_status 2 && expect_contains "$output" "unknown command 'deploy'" "the error"; then
    pass
fi

# build-elevation files the Copernicus DEM's heights into the elevation
# squares. Its source is a folder here rather than the public bucket: one tile
# the tool writes laid out as Copernicus lays theirs out, whose height at a
# post is a hundred metres plus its column, and the empty name of a 90 m tile
# beside it with no 30 m one, which is land the 30 m model withholds.
elevation_source="$cells_work/copernicus"
mkdir -p "$elevation_source"
run_script "trail-cells writes a tile laid out as Copernicus lays theirs out" \
    "$trail_cells" copernicus-fixture "$elevation_source/Copernicus_DSM_COG_10_S90_00_E010_00_DEM.tif" \
    --south -90 --west 10
expect_status 0 && pass
: > "$elevation_source/Copernicus_DSM_COG_30_S90_00_E011_00_DEM.tif"

run_script "trail-cells copernicus-tile reads the tile post for post" \
    "$trail_cells" copernicus-tile "$elevation_source/Copernicus_DSM_COG_10_S90_00_E010_00_DEM.tif" \
    --post 0,0 --post 3599,359
if expect_status 0 \
    && expect_contains "$output" "3600 × 360 posts from -89.0°N 10.0°E" "the tile" \
    && expect_contains "$output" $'0,0\t100.0' "the tile" \
    && expect_contains "$output" $'3599,359\t459.0' "the tile"; then
    pass
fi

elevation_out="$cells_work/elevation"
run_script "trail-cells build-elevation files a degree it reads, and one withheld with no heights" \
    "$trail_cells" build-elevation --out "$elevation_out" --area -90,10,-89,13 --name elevation-20000101-00 \
    --source "$elevation_source" --coarser "$elevation_source" --jobs 2
if expect_status 0 \
    && expect_contains "$output" "Filed 1 degrees and 1 withheld into 128 squares" "the build" \
    && expect_contains "$output" "Not marked complete" "the build" \
    && [[ -f "$elevation_out/elevation-20000101-00.pmtiles" && -f "$elevation_out/archive-build.json" ]]; then
    pass
elif [[ "$status" == 0 ]]; then
    fail "the build left no archive and record" "$(ls "$elevation_out")"
fi

elevation_archive="$elevation_out/elevation-20000101-00.pmtiles"
run_script "trail-cells elevation-height reads a post, the plane between posts, withheld ground and sea" \
    "$trail_cells" elevation-height "$elevation_archive" -89.5 10.5
on_post="$output"
run_script "" "$trail_cells" elevation-height "$elevation_archive" -89.5 10.501388888888889
between="$output"
run_script "" "$trail_cells" elevation-height "$elevation_archive" -89.5 11.5
withheld="$output"
run_script "trail-cells elevation-height reads a post, the plane between posts, withheld ground and sea" \
    "$trail_cells" elevation-height "$elevation_archive" -89.5 12.5
if expect_status 0 \
    && expect_contains "$on_post" $'280.0 m\televation1_1436_1524' "a post" \
    && expect_contains "$between" "280.5 m" "between two posts" \
    && expect_contains "$withheld" "no height" "withheld ground" \
    && expect_contains "$output" "0.0 m" "the sea"; then
    pass
fi

run_script "trail-cells upload-archive refuses an elevation build that is not the whole world" \
    "$trail_cells" upload-archive "$elevation_out"
if expect_status 1 && expect_contains "$output" "is not the whole world" "the error"; then
    pass
fi

# Nor is a build with no --area the whole world when its tiles come from a
# directory: a folder vouches for nothing, and the degrees it leaves out would
# read as sea level once uploaded. Only the public buckets, listed in full, are.
elevation_folder_out="$cells_work/elevation-folder"
run_script "trail-cells build-elevation marks a build from a folder partial, even without --area" \
    "$trail_cells" build-elevation --out "$elevation_folder_out" --name elevation-20000101-01 \
    --source "$elevation_source" --coarser "$elevation_source" --jobs 2
if expect_status 0 \
    && expect_contains "$output" "Filed 1 degrees and 1 withheld" "the build" \
    && expect_contains "$output" "Not marked complete" "the build" \
    && expect_contains "$(cat "$elevation_folder_out/archive-build.json")" '"complete" : false' "the record"; then
    pass
fi
run_script "trail-cells upload-archive refuses an elevation build from a folder" \
    "$trail_cells" upload-archive "$elevation_folder_out"
if expect_status 1 && expect_contains "$output" "is not the whole world" "the error"; then
    pass
fi

# Installed builds of the app read these files, so what the tool makes of the
# fixtures above is held to its digest: a line that changes is a file those
# builds would read another way. A square's file and an archive's tiles are
# unpacked first, and the lengths the packing decides are left out, because
# the system's compressor may pack one body into other bytes on another
# release of macOS. So are the times a build was made at.
cat > "$cells_work/digests.pl" <<'PERL'
use strict;
use warnings;
use Compress::Raw::Zlib;
use Digest::SHA qw(sha256_hex);

sub varint {
    my ($bytes, $at) = @_;
    my ($value, $shift) = (0, 0);
    while (1) {
        my $byte = ord substr($bytes, $$at++, 1);
        $value |= ($byte & 127) << $shift;
        return $value if $byte < 128;
        $shift += 7;
    }
}

# A square's file: four letters and a version, then the body unpacked.
sub unpacked {
    my ($file) = @_;
    my $at = 6;
    my $length = varint($file, \$at);
    my $body = substr($file, $at);
    if (ord(substr($file, 5, 1)) == 1) {
        my $packed = $body;
        my ($inflate) = Compress::Raw::Zlib::Inflate->new(-WindowBits => -MAX_WBITS());
        $inflate->inflate($packed, $body) == Z_STREAM_END or die "a square does not unpack";
    }
    length($body) == $length or die "a square is not as long as it says";
    return substr($file, 0, 5) . $body;
}

# An archive: its header but for where its sections are, its metadata, and
# each tile's id and file.
sub archive {
    my ($file) = @_;
    my ($root, $root_length, $metadata, $metadata_length, $leaves, $leaves_length, $tiles)
        = unpack('x8 Q<7', $file);
    $leaves_length == 0 or die "a fixture's archive has leaf directories";
    my $read = substr($file, 0, 8) . substr($file, 72, 55) . substr($file, $metadata, $metadata_length);
    my ($directory, $at) = (substr($file, $root, $root_length), 0);
    my $count = varint($directory, \$at);
    my @columns = map { [map { varint($directory, \$at) } 1 .. $count] } 1 .. 4;
    my ($id, $end) = (0, 0);
    for my $index (0 .. $count - 1) {
        my ($step, $run, $length, $offset) = map { $_->[$index] } @columns;
        $id += $step;
        $offset = $offset == 0 ? $end : $offset - 1;
        $end = $offset + $length;
        $read .= "\ntile $id $run\n" . unpacked(substr($file, $tiles + $offset, $length));
    }
    return $read;
}

for my $path (@ARGV) {
    open my $handle, '<:raw', $path or die "$path: $!";
    my $file = do { local $/; <$handle> };
    if ($path =~ /\.cell$/) {
        $file = unpacked($file);
    } elsif ($path =~ /\.pmtiles$/) {
        $file = archive($file);
    } else {
        $file =~ s/"(builtAt|packedAt)" : "[^"]*"/"$1"/g;
        $file =~ s/"bytes" : \d+/"bytes"/g;
    }
    print sha256_hex($file), "  $path\n";
}
PERL
cat > "$cells_work/digests.expected" <<'EOF'
4a02a2a894d36ae7d3a91b945fe30f9251ba440fd05007c2add0320e31bf287d  squares/cells/trails1_544_776.cell
14bf23433b881f092e4c47cd3ca97739b3086cfbf639d196b04208652d226012  squares/cells/trails1_550_771.cell
e392b3c648f8dedfae805a70a8f16bf447fd348325222fc6f3b537dabf86f6c0  squares/manifest.json
c5611a0ea2538ba073648e3e2739ed112e81b0dc50792cb3fb68e53b8b6b40fa  routes/cells/routes1_z10_136_194.cell
c5611a0ea2538ba073648e3e2739ed112e81b0dc50792cb3fb68e53b8b6b40fa  routes/cells/routes1_z12_272_388.cell
0e43f86a78c238031dff498993ca77f7bfa87118899fa0bc058c549c2a476aeb  routes/cells/routes1_z12_275_385.cell
a55d2d08da548d72f69d1644e2b7e8673f686756a9d691b0fe42c68875786e15  routes/cells/routes1_z14_544_776.cell
4814ff19fa3064f44a59f5f8404420f2a6a82ede48f2ebdcf7059aea57f48eaa  routes/cells/routes1_z14_550_771.cell
21452bbdec0518527727da6bb5109600309f6b3b7ce8939efa70d19f9c470e67  routes/cells/routes1_z14_551_771.cell
6ccd7ce9491c0a4a10485aeea14caeb7dc57ca4d749459579951e32d39962834  routes/cells/routes1_z7_34_48.cell
d1d1f4e0e912eb32c97121fc04311562c416b8cd4fa3070c99062573339f8a94  routes/routes-manifest.json
600e4aa9eeaa1f77a14460d2530f801337ddbafcb12918518f2c247139a04302  places/cells/places1_136_194.cell
a2e9f7964c0b25f13c2a6c38be7ac93c90381bb02ecf57481566a0b93e2496d8  places/cells/places1_137_192.cell
f50aafc6b30fc9ad73760f826d551f802f8be9d189abb3f0a7500b08d0b0333d  places/cells/places1_137_193.cell
a3cbd4bdc3fc28c21905fffdd475e566705ca4529402974bd2c40fe7dfc6c9c9  places/places-manifest.json
1c8a923bbbd2922ca36f4bbb58e6e14007701c3421d70681ff427b162e3d95b9  graph/cells/graph1_z10_547_357.cell
b3fc0f5a45124e1fec53e0beb99f6ce6a3ec64f02a3c1b079ca66544961f528f  graph/cells/graph1_z10_548_357.cell
20cbf30f4b0812ce1322b3ca59114c7fbf864ffd2e45dda95e6ede3a8ce0de61  graph/graph-manifest.json
6c7d12c3dfd1f05992d5995f8af3a5642cee215bd1c1315ba349e43404fff9b6  routing/archive-build.json
b6ad1ea1d25e47a66d2bcabafa2fdc2a7086a1c37baba815e9eb1ce0d73353ab  routing/routing-20261122-00.pmtiles
75c7174170a44959688a16a8a3225c42a4ec1317895eb76e79c7473742fc43c9  squares.archive/archive-build.json
9259811a7d12a6b2112094cfac586aa2e9987500891297e56fd567a6a377e720  squares.archive/trails-20261112-21.pmtiles
08e5b72a8017ac6e070a7bb6dfb36dcbdd973f36209eedd42427b5d7e5c21f33  routes.archive/archive-build.json
39e7d52316c30255133eaa5d720aa0ac01c4601e5c16af1fc3eddef50b5e5e72  routes.archive/routes-20261112-21.pmtiles
531391600a7cf7898005efb3da739f34a17e966bdafe806d8679f5b70120101b  places.archive/archive-build.json
1117356e2e9721e75f71542c0043f6d83e5c619a5e1f1522a9b80f1967853139  places.archive/places-20261112-21.pmtiles
d46bddaab76bf705c837df2576a1253bafa0f1dbab6c80881b2eeba046f017dd  elevation/archive-build.json
d0e88d31306e109b5e2e18877b79bc8f5001e1462734a962edd9b8a30c9bb481  elevation/elevation-20000101-00.pmtiles
EOF
run_script "trail-cells writes every set's files as the installed builds of the app read them" \
    bash -c 'cd "$1" && /usr/bin/perl digests.pl {squares,routes,places,graph}/{cells/*,*.json} \
        {routing,squares.archive,routes.archive,places.archive,elevation}/*' _ "$cells_work"
if expect_status 0; then
    if [[ "$output" == "$(cat "$cells_work/digests.expected")" ]]; then
        pass
    else
        fail "a file is not what it was" "$(diff "$cells_work/digests.expected" <(printf '%s\n' "$output"))"
    fi
fi

stub_bucket

# Scripts/trail-cells.sh's upload-archive puts the trail maker's archive in the
# bucket as the extras go, under the name the build gave it, and on the same
# condition that the name is still free.
routing_bucket="$bucket_work/routing-bucket"
mkdir -p "$routing_bucket"
STUB_BUCKET="$routing_bucket" \
    run_script "trail-cells upload-archive sends the trail maker's archive in parts under its own name" \
    "$trail_cells" upload-archive "$routing_out"
if expect_status 0 \
    && expect_contains "$calls" "stub-bucket/routing-20261122-00.pmtiles?uploads" "the requests" \
    && expect_contains "$calls" "-X POST -H If-None-Match: * -H Content-Type: application/xml" "the completion" \
    && expect_contains "$output" "uploaded routing-20261122-00.pmtiles" "the output" \
    && expect_contains "$output" "Next, Scripts/vector-archives.sh use routing-20261122-00, then publish." "the output"; then
    if cmp -s "$routing_bucket/routing-20261122-00.pmtiles" "$routing_out/routing-20261122-00.pmtiles"; then
        pass
    else
        fail "the bucket does not hold the archive"
    fi
fi

STUB_BUCKET="$routing_bucket" \
    run_script "trail-cells upload-archive refuses a routing name already in the bucket, before sending anything" \
    "$trail_cells" upload-archive "$routing_out"
if expect_status 1 \
    && expect_contains "$output" "routing-20261122-00.pmtiles is already in stub-bucket" "the error" \
    && expect_absent "$calls" "?uploads" "the requests"; then
    pass
fi

# A pack goes up as the trail maker's archive does, under the name the pack
# gave it and on the same condition.
STUB_BUCKET="$routing_bucket" \
    run_script "trail-cells upload-archive sends a pack in parts under its own name" \
    "$trail_cells" upload-archive "$cells_squares.archive"
if expect_status 0 \
    && expect_contains "$calls" "stub-bucket/trails-20261112-21.pmtiles?uploads" "the requests" \
    && expect_contains "$output" "uploaded trails-20261112-21.pmtiles" "the output" \
    && expect_contains "$output" "Next, Scripts/vector-archives.sh use trails-20261112-21, then publish." "the output"; then
    if cmp -s "$routing_bucket/trails-20261112-21.pmtiles" "$cells_squares.archive/trails-20261112-21.pmtiles"; then
        pass
    else
        fail "the bucket does not hold the archive"
    fi
fi

STUB_BUCKET="$routing_bucket" \
    run_script "trail-cells upload-archive refuses a name already in the bucket, before sending anything" \
    "$trail_cells" upload-archive "$cells_squares.archive"
if expect_status 1 \
    && expect_contains "$output" "trails-20261112-21.pmtiles is already in stub-bucket" "the error" \
    && expect_absent "$calls" "?uploads" "the requests"; then
    pass
fi

STUB_BUCKET="$routing_bucket" \
    run_script "trail-cells upload-archive refuses a directory that is no archive's, before sending anything" \
    "$trail_cells" upload-archive "$cells_squares"
if expect_status 1 \
    && expect_contains "$output" "holds no archive-build.json" "the error" \
    && expect_contains "$output" "If it holds a routing-build.json, an earlier build-routing wrote that: rename it" \
        "the error" \
    && expect_absent "$calls" "curl" "the requests"; then
    pass
fi

cells_partial_pack="$bucket_work/partial-pack"
mkdir -p "$cells_partial_pack"
cp "$routes_squares.archive/routes-20261112-21.pmtiles" "$cells_partial_pack/"
sed 's/"complete" : true/"complete" : false/' "$routes_squares.archive/archive-build.json" \
    > "$cells_partial_pack/archive-build.json"
STUB_BUCKET="$routing_bucket" \
    run_script "trail-cells upload-archive refuses an archive that is not the whole world, before sending anything" \
    "$trail_cells" upload-archive "$cells_partial_pack"
if expect_status 1 \
    && expect_contains "$output" "routes-20261112-21 is not the whole world" "the error" \
    && expect_absent "$calls" "curl" "the requests"; then
    pass
fi
