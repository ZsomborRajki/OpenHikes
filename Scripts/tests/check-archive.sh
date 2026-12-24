#!/usr/bin/env bash

source "$(dirname "${BASH_SOURCE[0]}")/support.sh"

# Scripts/check-archive.sh is all that stands between a release and a product
# shipped without one of its languages. Its languages are read from the
# project, so these cases run it against a project of their own, with two
# languages besides English, and an archive built to match. One of them shares
# the array's opening line, which a reading by line would drop.
archive_gate="$repository_root/Scripts/check-archive.sh"
archive_root="$work/archive-repo"
mkdir -p "$archive_root/OpenHikes.xcodeproj" "$archive_root/OpenHikes/SimulatedLocations"
cat > "$archive_root/OpenHikes.xcodeproj/project.pbxproj" <<'FIXTURE'
// !$*UTF8*$!
{
	objects = {
		A85E85452FE3EBF500558639 /* Project object */ = {
			isa = PBXProject;
			developmentRegion = en;
			hasScannedForEncodings = 0;
			knownRegions = (de,
				en,
				Base,
				"hr",
			);
			mainGroup = A85E85442FE3EBF500558639;
		};
	};
	rootObject = A85E85452FE3EBF500558639 /* Project object */;
}
FIXTURE
echo '<gpx/>' > "$archive_root/OpenHikes/SimulatedLocations/ThumseeLoop.gpx"
: > "$archive_root/OpenHikes/SimulatedLocations/.DS_Store"

cat > "$stub_bin/lipo" <<'STUB'
#!/usr/bin/env bash
printf 'lipo %s\n' "$*" >> "$STUB_CALL_LOG"
printf '%s\n' "${STUB_LIPO_ARCHS-arm64}"
STUB
cat > "$stub_bin/nm" <<'STUB'
#!/usr/bin/env bash
printf 'nm %s\n' "$*" >> "$STUB_CALL_LOG"
printf '%s\n' "${STUB_NM_IMPORTS-_\$s5UIKit26LayoutRegionV3bar6onEdge6extentFZ}"
STUB
chmod +x "$stub_bin/lipo" "$stub_bin/nm"

# A whole archive: the four products, each with both languages, and the dSYMs.
make_archive() {
    local archive="$1" product language
    rm -rf "$archive"
    local app="$archive/Products/Applications/OpenHikes.app"
    for product in "$app" "$app/PlugIns/OpenWidgetExtension.appex" \
        "$app/Watch/OpenHikesWatch.app" \
        "$app/Watch/OpenHikesWatch.app/PlugIns/OpenHikesWatchWidgets.appex"; do
        for language in de hr; do
            mkdir -p "$product/$language.lproj"
        done
    done
    : > "$app/OpenHikes"
    mkdir -p "$archive/dSYMs/OpenHikes.app.dSYM" "$archive/dSYMs/OpenWidgetExtension.appex.dSYM"
}

archive="$work/OpenHikes.xcarchive"
archived_app="$archive/Products/Applications/OpenHikes.app"
watch_widgets="$archived_app/Watch/OpenHikesWatch.app/PlugIns/OpenHikesWatchWidgets.appex"

run_archive() {
    run_script "$1" env OPENHIKES_REPOSITORY_ROOT="$archive_root" "$archive_gate" "$archive"
}

make_archive "$archive"
run_archive "check-archive passes an archive that carries every product's languages"
if expect_status 0 \
    && expect_contains "$output" "ok      $watch_widgets/hr.lproj" "the checks" \
    && expect_contains "$output" "ok      the bar layout region is compiled in" "the checks" \
    && expect_contains "$output" "no StoreKit configuration or UI-test fixture" "the checks" \
    && expect_absent "$output" "en.lproj" "the checks" \
    && expect_absent "$output" "Base.lproj" "the checks"; then
    pass
fi

make_archive "$archive"
rm -rf "$watch_widgets/hr.lproj"
run_archive "check-archive fails an archive missing one product's hr.lproj"
if expect_status 1 \
    && expect_contains "$output" "::error::The archive is missing $watch_widgets/hr.lproj" "the annotation" \
    && expect_contains "$output" "ok      $watch_widgets/de.lproj" "the checks"; then
    pass
fi

make_archive "$archive"
rm -rf "$archive/Products/Applications/OpenHikes.app/de.lproj"
run_archive "check-archive fails an archive missing the language on knownRegions' opening line"
if expect_status 1 \
    && expect_contains "$output" "::error::The archive is missing $archived_app/de.lproj" "the annotation"; then
    pass
fi

make_archive "$archive"
rm -rf "$archive/dSYMs/OpenWidgetExtension.appex.dSYM"
run_archive "check-archive fails an archive without the widget's dSYM"
if expect_status 1 \
    && expect_contains "$output" "missing $archive/dSYMs/OpenWidgetExtension.appex.dSYM" "the annotation"; then
    pass
fi

make_archive "$archive"
STUB_LIPO_ARCHS="x86_64" run_archive "check-archive fails a binary with no device slice"
if expect_status 1 && expect_contains "$output" "no arm64 slice" "the annotation"; then
    pass
fi

make_archive "$archive"
STUB_NM_IMPORTS="_objc_msgSend" run_archive "check-archive fails an app built without the newer SDK's bar layout"
if expect_status 1 && expect_contains "$output" "never asks UIKit for a bar's layout region" "the annotation"; then
    pass
fi

make_archive "$archive"
echo '<gpx/>' > "$archived_app/ThumseeLoop.gpx"
mkdir -p "$archived_app/Configuration"
: > "$archived_app/Configuration/OpenHikes.storekit"
run_archive "check-archive fails an app carrying a UI-test fixture and a StoreKit configuration"
if expect_status 1 \
    && expect_contains "$output" "UI-test fixture in the archived app: ThumseeLoop.gpx" "the annotation" \
    && expect_contains "$output" "StoreKit configuration in the archived app: Configuration/OpenHikes.storekit" "the annotation" \
    && expect_absent "$output" "fixture in the archived app: .DS_Store" "the annotation"; then
    pass
fi

# A project read as having no languages but English is a check of nothing.
english_root="$work/archive-repo-english"
mkdir -p "$english_root/OpenHikes.xcodeproj"
cp -R "$archive_root/OpenHikes" "$english_root/"
printf '{ objects = { P = { isa = PBXProject; knownRegions = (en, Base); }; }; rootObject = P; }\n' \
    > "$english_root/OpenHikes.xcodeproj/project.pbxproj"
make_archive "$archive"
run_script "check-archive refuses a project with no language but English" \
    env OPENHIKES_REPOSITORY_ROOT="$english_root" "$archive_gate" "$archive"
if expect_status 1 && expect_contains "$output" "Found no languages but English" "the annotation"; then
    pass
fi

# And the project itself: every language it knows is looked for, so a new one
# is checked from the change that adds it.
rm -rf "$archive"
mkdir -p "$archive"
run_script "check-archive looks for every language the real project knows" "$archive_gate" "$archive"
if expect_status 1 \
    && expect_contains "$output" "missing $watch_widgets/de.lproj" "the checks" \
    && expect_contains "$output" "missing $watch_widgets/hr.lproj" "the checks" \
    && expect_absent "$output" "en.lproj" "the checks" \
    && expect_absent "$output" "Base.lproj" "the checks"; then
    pass
fi
