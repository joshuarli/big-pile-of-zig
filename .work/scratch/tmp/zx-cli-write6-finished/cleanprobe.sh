#!/bin/sh
set -eu
cd .work/tmp/cleanprobe
for binary in "$RB/xsht" "$B/zxsht"; do
    for scenario in interferes fails; do
        set -- test --jobs 1 --events-jsonl "$PWD/$scenario.${binary##*/}.jsonl" --exact-id "tests/cases.xsh::$scenario"
        if [ "$scenario" = interferes ]; then set -- "$@" --exact-id tests/cases.xsh::unstarted; fi
        status=0
        "$binary" "$@" >"$scenario.${binary##*/}.out" 2>&1 || status=$?
        if [ "$scenario" = interferes ]; then test "$status" = 2; else test "$status" = 1; fi
        jaq -se '.[-1].reason.kind == "cleanup_failure" and (.[-1].counts.failed == 1 or .[-1].counts.not_executed == 1)' "$scenario.${binary##*/}.jsonl"
        tail -1 "$scenario.${binary##*/}.jsonl"
    done
done
