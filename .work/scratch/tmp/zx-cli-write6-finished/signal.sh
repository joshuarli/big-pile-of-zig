#!/bin/sh
set -eu
for tool in "$RB/xsh" "$B/zxsh"; do
    status=0
    "$tool" "$1" || status=$?
    printf '%s -> %s\n' "$tool" "$status"
done
