#!/bin/sh
set -eu

if [ "$#" -ne 1 ]; then
    echo 'usage: sh scripts/test-zxsh-repomod.sh REFERENCE_EVENTS_JSONL' >&2
    exit 2
fi
gate=./scripts/zxsh-repomod.sh
sh "$gate" 0 <"$1"
if sh "$gate" 1 <"$1"; then
    echo 'accepted a failing runner' >&2
    exit 1
fi

for mutation in \
    'del(.[-1])' \
    '.[-1].status = 2' \
    '.[-1].counts.passed -= 1' \
    '.[1].run_id += "other"' \
    '.[1].schema = 2' \
    'del(.[1])' \
    '.[1].worker = 2' \
    '.[1].start_offset_ns = -1' \
    '.[1:1] = [.[1]]' \
    '.[1:-1] |= reverse' \
    '(.[] | select(.event == "case_finished")).outcome = "failed"' \
    '(.[] | select(.event == "case_finished")).outcome = "skipped"' \
    '(.[] | select(.event == "case_finished")).outcome = "timed_out"' \
    '(.[] | select(.event == "case_finished")).reason = {}' \
    '.[0].selected |= map("other/" + .) | (.[] | select(has("case_id"))).case_id |= "other/" + .'
do
    events=$(jaq -sc "($mutation)[]" "$1")
    if sh "$gate" 0 <<EOF
$events
EOF
    then
        echo "accepted mutation: $mutation" >&2
        exit 1
    fi
done
echo 'Repomod negative controls passed'
