#!/bin/sh
set -eu

if [ "$#" -lt 1 ] || [ "$#" -gt 2 ]; then
    echo "usage: $0 RESULTS-DIR [EXPECTED-REVISION]" >&2
    exit 2
fi
dir=$1
expected_revision=${2:-${EXPECTED_REVISION:-}}
if [ -z "$expected_revision" ]; then
    echo "usage: $0 RESULTS-DIR EXPECTED-REVISION" >&2
    echo "or set EXPECTED_REVISION" >&2
    exit 2
fi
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
