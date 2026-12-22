#!/usr/bin/env bash
#
# Writes the build settings that keep the suites the Thread sanitizer job does
# not run out of its build. The job runs under a tenth of OpenHikesTests, and
# compiling the rest was most of its time.
#
# It is handed the job's own list of suites, the one its test command selects
# from, so a suite added there needs no second edit. A file is left out only
# when every suite it declares or extends is off that list:
#
#   - a file with no suite in it stays, whatever it is;
#   - a suite's `Suite+Something.swift` files go or stay with the suite;
#   - a suite nested in `extension WidgetFeedSuites` goes by the enclosing type.
#
# So the mistake this can make is a helper written beside a suite that is left
# out, and that is a compile error in the file that uses it, never a test that
# quietly did not run. Its cure is a file of its own for the helper.
#
# A suite is read off its type's declaration at column 0. One the list names
# and no file declares is refused here, a whole build before
# Scripts/check-sanitized-selection.sh would miss it.
#
# Exit status:
#   0  the settings were written
#   1  the list names a suite that no file declares
#   2  bad usage

set -euo pipefail

repository_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=lib/args.sh
source "$repository_root/Scripts/lib/args.sh"

usage() {
    cat <<'EOF'
Usage: Scripts/sanitized-sources.sh --xcconfig <path> [--tests <folder>] <suite>...

Writes an xcconfig that leaves the files of every other suite out of the test
target, for `xcodebuild -xcconfig`.

Options:
  --xcconfig <path>  Where to write the settings (required)
  --tests <folder>   The test target's folder, named as the target is
                     (default: OpenHikesTests)
  -h, --help         Show this help
EOF
}

xcconfig=""
tests="$repository_root/OpenHikesTests"
suites=()
while [[ $# -gt 0 ]]; do
    case "$1" in
        --xcconfig)
            require_value "$1" "${2:-}"
            xcconfig="$2"
            shift 2
            ;;
        --tests)
            require_value "$1" "${2:-}"
            tests="${2%/}"
            shift 2
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        -*)
            echo "error: unknown option '$1'." >&2
            usage >&2
            exit 2
            ;;
        *)
            suites+=("$1")
            shift
            ;;
    esac
done

if [[ -z "$xcconfig" || ${#suites[@]} -eq 0 ]]; then
    echo "error: give --xcconfig and the suites to keep." >&2
    usage >&2
    exit 2
fi
if [[ ! -d "$tests" ]]; then
    echo "error: no test folder at $tests." >&2
    exit 2
fi

target="$(basename "$tests")"

files=()
while IFS= read -r file; do
    files+=("$file")
done < <(cd "$tests" && find . -name '*.swift' | sed 's|^\./||' | sort)
if [[ ${#files[@]} -eq 0 ]]; then
    echo "error: no Swift file in $tests." >&2
    exit 2
fi

# One line per file to leave out, relative to the test folder, or
# `unknown<TAB><suite>` for a suite on the list that no file declares.
decided="$(
    cd "$tests"
    awk -v selected="${suites[*]}" '
        BEGIN {
            count = split(selected, names, " ")
            for (i = 1; i <= count; i++) {
                sub(/\/.*/, "", names[i])
                keep[names[i]] = 1
            }
        }
        FNR == 1 { attributed = 0; type = "" }
        /^@Suite/ { attributed = 1 }
        /^[A-Za-z@]/ {
            line = $0
            gsub(/"[^"]*"/, "", line)
            if (match(line, /(^|[ )])(struct|class|enum|actor|extension) +[A-Za-z_][A-Za-z0-9_]*/)) {
                type = substr(line, RSTART, RLENGTH)
                sub(/.* /, "", type)
                owners[FILENAME] = owners[FILENAME] " " type
                if (attributed) suite[type] = 1
                attributed = 0
            }
        }
        /^[ \t]+@(Test|Suite)/ { if (type != "") suite[type] = 1 }
        /^}/ { type = "" }
        END {
            for (name in keep) if (!(name in suite)) print "unknown\t" name
            for (file in owners) {
                count = split(owners[file], names, " ")
                declared = 0
                kept = 0
                for (i = 1; i <= count; i++) {
                    if (!(names[i] in suite)) continue
                    declared = 1
                    if (names[i] in keep) kept = 1
                }
                if (declared && !kept) print file
            }
        }
    ' "${files[@]}" | sort
)"

unknown="$(sed -n $'s/^unknown\t//p' <<< "$decided")"
if [[ -n "$unknown" ]]; then
    while IFS= read -r name; do
        echo "::error::$name is on the sanitized list, and no file in $target declares that suite." >&2
    done <<< "$unknown"
    exit 1
fi

# The setting reaches every target in the build, so the list is the test
# target's own, found through the target's name.
mkdir -p "$(dirname "$xcconfig")"
left_out=0
{
    printf 'EXCLUDED_SOURCE_FILE_NAMES = $(inherited) $(SANITIZED_LEAVES_OUT_$(TARGET_NAME))\n'
    printf 'SANITIZED_LEAVES_OUT_%s =' "$target"
    while IFS= read -r file; do
        [[ -n "$file" ]] || continue
        printf ' */%s/%s' "$target" "$file"
        left_out=$(( left_out + 1 ))
    done <<< "$decided"
    printf '\n'
} > "$xcconfig"

echo "Compiling $(( ${#files[@]} - left_out )) of the ${#files[@]} files in $target;" \
    "the other $left_out belong to suites this job does not run."
