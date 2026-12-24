#!/usr/bin/env bash

source "$(dirname "${BASH_SOURCE[0]}")/support.sh"

current="the source extraction guard rejects hidden copy and accepts localized helpers"
if "$repository_root/Scripts/check-string-extraction.sh" --self-test; then
    pass
else
    fail "the source extraction fixtures failed"
fi
