#!/bin/sh
set -eu

dir=$1
expected_revision=$2
record="$dir/results.json"

if [ ! -f "$record" ]; then
    echo "check-record: missing $record" >&2
    exit 1
fi

revision=$(jaq -r '.revision' "$record")
compiler=$(jaq -r '.compiler' "$record")
executed=$(jaq -r '.counts.native + .counts.emulated' "$record")

if [ "$revision" != "$expected_revision" ]; then
    echo "check-record: revision $revision is not $expected_revision" >&2
    exit 1
fi
if [ "$compiler" != "0.17.1" ]; then
    echo "check-record: compiler $compiler is not the pinned 0.17.1" >&2
    exit 1
fi
case "$executed" in
    ''|*[!0-9]*)
        echo "check-record: malformed executed count '$executed'" >&2
        exit 1
        ;;
esac
if [ "$executed" -le 0 ]; then
    echo "check-record: no native or emulated profile executed" >&2
    exit 1
fi

echo "check-record: $revision with compiler $compiler, $executed executed profile(s)"
