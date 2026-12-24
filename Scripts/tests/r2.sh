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
if expect_status 0 && expect_contains "$output" "[200][abc-2][7][][]" "the output"; then
    pass
fi

run_script "head_status and head_field read the last of several answers, and nothing out of the ones before it" \
    bash -c 'source "$1"
        head="$(printf "HTTP/2 503 \r\nretry-after: 1\r\ncontent-length: 0\r\n\r\nHTTP/2 200 \r\ncontent-length: 7\r\n\r\n")"
        printf "[%s]" "$(head_status <<< "$head")" "$(head_field content-length <<< "$head")" \
            "$(head_field retry-after <<< "$head")"' _ "$repository_root/Scripts/lib/r2.sh"
if expect_status 0 && expect_contains "$output" "[200][7][]" "the output"; then
    pass
fi
