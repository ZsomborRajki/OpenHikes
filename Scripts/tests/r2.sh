#!/usr/bin/env bash

source "$(dirname "${BASH_SOURCE[0]}")/support.sh"

# What the readers print, brackets around it so that a carriage return left at
# a line's end, or the ETag's quotes, would show.
run_script "head_status and head_field read a value whole, and print nothing for a header that is not there" \
    bash -c 'source "$1"
        head="$(printf "HTTP/2 200 \r\netag: \"abc-2\"\r\nContent-Length: 7\r\n\r\n")"
        printf "[%s]" "$(head_status <<< "$head")" "$(head_field etag <<< "$head")" \
            "$(head_field content-length <<< "$head")" "$(head_field x-amz-meta-sha256 <<< "$head")" \
            "$(head_status < /dev/null)"' _ "$repository_root/Scripts/lib/r2.sh"
check 0 output+ "[200][abc-2][7][][]"

run_script "head_status and head_field read the last of several answers, and nothing out of the ones before it" \
    bash -c 'source "$1"
        head="$(printf "HTTP/2 503 \r\nretry-after: 1\r\ncontent-length: 0\r\n\r\nHTTP/2 200 \r\ncontent-length: 7\r\n\r\n")"
        printf "[%s]" "$(head_status <<< "$head")" "$(head_field content-length <<< "$head")" \
            "$(head_field retry-after <<< "$head")"' _ "$repository_root/Scripts/lib/r2.sh"
check 0 output+ "[200][7][]"

stub_bucket

# The request that completes an upload in parts is its last, hours in, so one
# bad answer to it may not cost the parts. R2 answers an attempt after one that
# landed with a 412, the key being taken, or a 404, the upload being gone.
printf 'archive' > "$work/archive.pmtiles"
send_in_parts() {
    run_script "$1" bash -c 'set -euo pipefail
        source "$1/lib/args.sh"
        source "$1/lib/r2.sh"
        r2_load_keys
        r2_put_parts "$2" archive.pmtiles 1' _ "$repository_root/Scripts" "$work/archive.pmtiles"
}
for completions in "busy answered" "dropped answered" "busy lost answered" "lost gone"; do
    rm -f "$STUB_BUCKET/archive.pmtiles"
    STUB_COMPLETIONS="$completions" send_in_parts "r2_put_parts completes an upload whose completion goes: $completions"
    if expect_status 0 && expect_contains "$output" "r2: uploaded archive.pmtiles (7 bytes) as" "the output"; then
        if cmp -s "$work/archive.pmtiles" "$STUB_BUCKET/archive.pmtiles"; then pass; else fail "the bucket lacks it"; fi
    fi
done

for completions in busy:503 dropped:000 hollow:200; do
    rm -f "$STUB_BUCKET/archive.pmtiles"
    STUB_COMPLETIONS="${completions%:*}" \
        send_in_parts "r2_put_parts abandons an upload whose every completion is ${completions%:*}, and says so"
    check 1 \
        output+ "R2 answered ${completions#*:} to completing the upload of archive.pmtiles" \
        calls+ "-X DELETE https://stub-account.r2.cloudflarestorage.com/stub-bucket/archive.pmtiles?uploadId="
done

# A plain `status="$(curl …)"` would end the script here, with nothing said. An
# answer cut short can carry a 200.
cat > "$stub_bin/curl" <<'STUB'
#!/usr/bin/env bash
printf '200'
exit 18
STUB
run_script "r2_delete says that R2 gave it no whole answer" bash -c 'set -euo pipefail
    source "$1/lib/args.sh"
    source "$1/lib/r2.sh"
    r2_load_keys
    r2_delete archive.pmtiles' _ "$repository_root/Scripts"
check 1 output+ "R2 answered 000 to deleting archive.pmtiles"
