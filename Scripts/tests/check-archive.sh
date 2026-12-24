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
check 0 \
    output+ "ok      $watch_widgets/hr.lproj" \
    output+ "ok      the bar layout region is compiled in" \
    output+ "no StoreKit configuration or UI-test fixture" \
    output- "en.lproj" \
    output- "Base.lproj"

make_archive "$archive"
rm -rf "$watch_widgets/hr.lproj"
run_archive "check-archive fails an archive missing one product's hr.lproj"
check 1 \
    output+ "::error::The archive is missing $watch_widgets/hr.lproj" \
    output+ "ok      $watch_widgets/de.lproj"

make_archive "$archive"
rm -rf "$archive/Products/Applications/OpenHikes.app/de.lproj"
run_archive "check-archive fails an archive missing the language on knownRegions' opening line"
check 1 output+ "::error::The archive is missing $archived_app/de.lproj"

make_archive "$archive"
rm -rf "$archive/dSYMs/OpenWidgetExtension.appex.dSYM"
run_archive "check-archive fails an archive without the widget's dSYM"
check 1 output+ "missing $archive/dSYMs/OpenWidgetExtension.appex.dSYM"

make_archive "$archive"
STUB_LIPO_ARCHS="x86_64" run_archive "check-archive fails a binary with no device slice"
check 1 output+ "no arm64 slice"

make_archive "$archive"
STUB_NM_IMPORTS="_objc_msgSend" run_archive "check-archive fails an app built without the newer SDK's bar layout"
check 1 output+ "never asks UIKit for a bar's layout region"

make_archive "$archive"
echo '<gpx/>' > "$archived_app/ThumseeLoop.gpx"
mkdir -p "$archived_app/Configuration"
: > "$archived_app/Configuration/OpenHikes.storekit"
run_archive "check-archive fails an app carrying a UI-test fixture and a StoreKit configuration"
check 1 \
    output+ "UI-test fixture in the archived app: ThumseeLoop.gpx" \
    output+ "StoreKit configuration in the archived app: Configuration/OpenHikes.storekit" \
    output- "fixture in the archived app: .DS_Store"

# A project read as having no languages but English is a check of nothing.
english_root="$work/archive-repo-english"
mkdir -p "$english_root/OpenHikes.xcodeproj"
cp -R "$archive_root/OpenHikes" "$english_root/"
printf '{ objects = { P = { isa = PBXProject; knownRegions = (en, Base); }; }; rootObject = P; }\n' \
    > "$english_root/OpenHikes.xcodeproj/project.pbxproj"
make_archive "$archive"
run_script "check-archive refuses a project with no language but English" \
    env OPENHIKES_REPOSITORY_ROOT="$english_root" "$archive_gate" "$archive"
check 1 output+ "Found no languages but English"

# And the project itself: every language it knows is looked for, so a new one
# is checked from the change that adds it.
rm -rf "$archive"
mkdir -p "$archive"
run_script "check-archive looks for every language the real project knows" "$archive_gate" "$archive"
check 1 \
    output+ "missing $watch_widgets/de.lproj" \
    output+ "missing $watch_widgets/hr.lproj" \
    output- "en.lproj" \
    output- "Base.lproj"

# No script looks at the project's settings. Xcode's editor writes one into the
# target it was opened on, and that target, left behind by the next change to
# the project's own, still builds. So does a Release left behind by Debug.
plutil -convert json -o "$work/project.json" "$repository_root/OpenHikes.xcodeproj/project.pbxproj"
run_script "every target builds with the project's settings, and Release with Debug's floors and Swift" jq -r '
    .objects as $o
    | def configurations: $o[.buildConfigurationList].buildConfigurations[] | $o[.];
    $o[.rootObject] as $project
    | [$project | configurations | .buildSettings] as $shared
    | ("IPHONEOS_DEPLOYMENT_TARGET", "WATCHOS_DEPLOYMENT_TARGET", "SWIFT_VERSION",
        "SWIFT_DEFAULT_ACTOR_ISOLATION", "SWIFT_APPROACHABLE_CONCURRENCY",
        "SWIFT_TREAT_WARNINGS_AS_ERRORS", "SWIFT_UPCOMING_FEATURE_MEMBER_IMPORT_VISIBILITY"
        | select([$shared[][.]] | unique | length != 1 or .[0] == null)
        | "wrong: the project does not set \(.) alike in Debug and Release"),
      ($project.targets[] | $o[.] | .name as $target
        | configurations | .name as $configuration | .buildSettings | keys[]
        | select(sub("\\[.*"; "") | IN($shared[] | keys[]))
        | "wrong: \($target) has its own \(.) in \($configuration)")
' "$work/project.json"
check 0 output- "wrong:"
