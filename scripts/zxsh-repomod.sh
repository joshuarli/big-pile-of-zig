#!/bin/sh
set -eu

if [ "$#" -ne 1 ]; then
    echo 'usage: sh scripts/zxsh-repomod.sh RUNNER_STATUS < EVENTS_JSONL' >&2
    exit 2
fi
if [ "$1" != 0 ]; then
    echo 'Repomod runner did not succeed' >&2
    exit 1
fi

ids=$(jaq -Rser -f ./scripts/zxsh-repomod.jaq) || exit 1
actual=$(sha256sum <<EOF
$ids
EOF
)
if [ "${actual%% *}" != dd8b4f5ae7bc26bf523998ad2206d469fc2dcab547148f5e704b53e59efe65c0 ]; then
    echo 'Repomod case IDs differ from Stuff 3bc0b34c' >&2
    exit 1
fi
echo 'Repomod: all 1396 pinned cases passed'
