#!/usr/bin/env bash

source "$(dirname "${BASH_SOURCE[0]}")/support.sh"

echo "String catalog order"

# Scripts/lib/sort-string-catalogs.swift rewrites every catalog in the
# repository on each sync, so what it must never do is change one: only whole
# entries move, and each keeps its own text — the IDE's blank line inside an
# empty entry, and the one comma that marks every entry but the last.
catalog_sorter="$repository_root/Scripts/lib/sort-string-catalogs.swift"
catalog_work="$work/catalogs"
mkdir -p "$catalog_work"

# The order `xcstringstool sync` writes: bytes, so both capitals come first
# and the straight apostrophe sorts away from the curly one.
cat > "$catalog_work/byte-order.xcstrings" <<'CATALOG'
{
  "sourceLanguage" : "en",
  "strings" : {
    "Add More Photos" : {

    },
    "Add a photo" : {

    },
    "Couldn't finish" : {

    },
    "Couldn’t Add Photo" : {
      "localizations" : {
        "en" : {
          "stringUnit" : {
            "state" : "new",
            "value" : "Couldn’t Add Photo"
          }
        }
      }
    },
    "Delete Photo" : {
      "comment" : "A button"
    },
    "Delete photo" : {

    }
  },
  "version" : "1.1"
}
CATALOG
# The order Xcode's IDE saves the same catalog in.
cat > "$catalog_work/ide-order.xcstrings" <<'CATALOG'
{
  "sourceLanguage" : "en",
  "strings" : {
    "Add a photo" : {

    },
    "Add More Photos" : {

    },
    "Couldn’t Add Photo" : {
      "localizations" : {
        "en" : {
          "stringUnit" : {
            "state" : "new",
            "value" : "Couldn’t Add Photo"
          }
        }
      }
    },
    "Couldn't finish" : {

    },
    "Delete photo" : {

    },
    "Delete Photo" : {
      "comment" : "A button"
    }
  },
  "version" : "1.1"
}
CATALOG

cp "$catalog_work/byte-order.xcstrings" "$catalog_work/sorted.xcstrings"
run_script "sort-string-catalogs writes the IDE's order and nothing else" \
    swift "$catalog_sorter" "$catalog_work/sorted.xcstrings"
if expect_status 0; then
    if cmp -s "$catalog_work/sorted.xcstrings" "$catalog_work/ide-order.xcstrings"; then
        pass
    else
        fail "the sorted catalog is not the IDE's" \
            "$(diff "$catalog_work/ide-order.xcstrings" "$catalog_work/sorted.xcstrings" || true)"
    fi
fi

cp "$catalog_work/ide-order.xcstrings" "$catalog_work/already.xcstrings"
run_script "sort-string-catalogs leaves a catalog in the IDE's order as it was" \
    swift "$catalog_sorter" "$catalog_work/already.xcstrings"
if expect_status 0; then
    if cmp -s "$catalog_work/already.xcstrings" "$catalog_work/ide-order.xcstrings"; then
        pass
    else
        fail "a sorted catalog was rewritten" \
            "$(diff "$catalog_work/ide-order.xcstrings" "$catalog_work/already.xcstrings" || true)"
    fi
fi

# Two spaces short on its entries, as a hand edit or another tool might leave
# it: not the layout this reads, so it must be refused rather than reshuffled.
sed 's/^    /  /' "$catalog_work/byte-order.xcstrings" > "$catalog_work/unexpected.xcstrings"
cp "$catalog_work/unexpected.xcstrings" "$catalog_work/unexpected-before.xcstrings"
run_script "sort-string-catalogs refuses a layout it does not read and writes nothing" \
    swift "$catalog_sorter" "$catalog_work/unexpected.xcstrings"
if expect_status 1 && expect_contains "$output" "error:" "the output"; then
    if cmp -s "$catalog_work/unexpected.xcstrings" "$catalog_work/unexpected-before.xcstrings"; then
        pass
    else
        fail "the refused catalog was rewritten anyway"
    fi
fi

echo "String catalog check"

# A catalog behind the source has to be the exit status of --check, not a
# message. The stubbed xcstringstool stands in for the sync, and the derived
# data is a folder of empty .stringsdata files, one per target, which the script
# only needs to find.
catalog_check="$repository_root/Scripts/sync-string-catalogs.sh"
catalog_dd="$work/catalog-dd"
for target in OpenHikes OpenWidgetExtension OpenHikesWatch OpenHikesWatchWidgets; do
    target_dir="$catalog_dd/Build/Intermediates.noindex/OpenHikes.build/Debug-iphonesimulator/$target.build"
    mkdir -p "$target_dir"
    : > "$target_dir/Example.stringsdata"
done

unset STUB_CATALOG_BEHIND || true
catalog_hashes_before="$(shasum -a 256 \
    "$repository_root"/{OpenHikes,OpenWidget,OpenHikesWatch,OpenHikesWatchWidgets}/Localizable.xcstrings)"
run_script "sync-string-catalogs --check passes when every catalog is current" \
    "$catalog_check" --check "$catalog_dd"
if expect_status 0 \
    && expect_contains "$output" "current OpenHikes/Localizable.xcstrings" "the output" \
    && expect_contains "$calls" "swiftc -c -emit-localized-strings" "the shared extraction" \
    && expect_contains "$calls" "SharedTargetStrings.stringsdata" "the shared strings passed to sync"; then
    pass
fi

STUB_CATALOG_BEHIND=1 run_script "sync-string-catalogs --check exits 2 and names a catalog that is behind" \
    "$catalog_check" --check "$catalog_dd"
if expect_status 2 && expect_contains "$output" "OpenHikes/Localizable.xcstrings is out of date" "the output"; then
    pass
fi

run_script "sync-string-catalogs --check changes no catalog in the checkout" \
    shasum -a 256 \
    "$repository_root"/{OpenHikes,OpenWidget,OpenHikesWatch,OpenHikesWatchWidgets}/Localizable.xcstrings
if expect_status 0; then
    if [[ "$output" == "$catalog_hashes_before" ]]; then pass
    else fail "a catalog changed during --check"; fi
fi

STUB_SHARED_EXTRACTION_FAIL=1 run_script "sync refuses a failed shared extraction" \
    "$catalog_check" --check "$catalog_dd"
if expect_status 1 \
    && expect_contains "$output" "shared localized strings could not be extracted" "the error" \
    && expect_absent "$calls" "xcstringstool sync" "the rejected sync"; then
    pass
fi
