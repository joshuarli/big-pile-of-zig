#!/bin/sh
set -eu
export DOCKER="$PWD/.work/tmp/bin/docker" REFERENCE="$PWD/../../tmp/repofull-3bc0b34c-rust34.events34.jsonl" ZXSH_PARITY_FIXTURE_CONTAINER=bpoz-linux-fixtures
gate=scripts/zxsh-repomod-gate.sh
repo=$HOME/repos/laputa-systems/stuff
tools=../../tmp/repomod-tools
runner=.work/tmp/bin/zxsht
if dash "$gate" "$repo" "$tools" "$runner.missing"; then exit 1; fi
if dash "$gate" "$repo" .work/tmp "$runner"; then exit 1; fi
if dash "$gate" .work/tmp/not-repo "$tools" "$runner"; then exit 1; fi
if ZXSH_PARITY_FIXTURE_CONTAINER= dash "$gate" "$repo" "$tools" "$runner"; then exit 1; fi
for MODE in pass exit1 truncate noevents signal; do
    export MODE
    status=0
    "$@" "$gate" "$repo" "$tools" "$runner" >.work/tmp/msg || status=$?
    run=$(cut -d ' ' -f 3 .work/tmp/msg | head -1)
    test -n "$run" && test ! -e "$run/stuff" && test ! -e "$run/stuff.tar" || exit 1
    printf '%s exit %s\n' "$MODE" "$status"
    case "$MODE" in
        pass) test "$status" = 0 && cmp "$REFERENCE" "$run/events.jsonl" || exit 1 ;;
        exit1) test "$status" = 1 && test "$(cat "$run/status")" = 1 && cmp "$REFERENCE" "$run/events.jsonl" || exit 1 ;;
        truncate|noevents) test "$status" = 1 && test "$(cat "$run/status")" = 0 || exit 1 ;;
        signal) test "$status" = 143 ;;
    esac
done
