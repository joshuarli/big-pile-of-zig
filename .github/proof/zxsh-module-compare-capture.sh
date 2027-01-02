#!/usr/bin/env bash
set -euo pipefail
# Observe only existing comparator-event files via held read-only descriptors.
# The comparator deletes its own temp tree; held fds preserve the exact final
# bytes without changing comparator source, runtime executable, or timing limits.
scratch=$1 out=$2; shift 2
test ! -e "$scratch"; mkdir "$scratch" "$out"
shopt -s nullglob dotglob
declare -A fds paths
bad=0
scan() {
    local arm suite key path fd
    for arm in xsh zxsh; do
        for suite in src-buildlib-xsh tests-xsh; do
            key="$arm-$suite"
            for path in "$scratch"/*/"$arm"/"$suite.jsonl"; do
                test -f "$path" || continue
                if [[ -v fds[$key] ]]; then
                    if [[ "$path" != "${paths[$key]}" || ! "$path" -ef /proc/$$/fd/${fds[$key]} ]]; then bad=1; fi
                else
                    if exec {fd}<"$path"; then fds[$key]=$fd; paths[$key]=$path; else bad=1; fi
                fi
            done
        done
    done
}
TMPDIR="$scratch" "$@" >"$out/comparator.stdout" 2>"$out/comparator.stderr" &
child=$!
while kill -0 "$child" 2>/dev/null; do scan; sleep 0.1; done
rc=0; wait "$child" || rc=$?
scan
printf '%s\n' "$rc" >"$out/comparator.status"
for key in xsh-src-buildlib-xsh xsh-tests-xsh zxsh-src-buildlib-xsh zxsh-tests-xsh; do
    if [[ ! -v fds[$key] ]]; then bad=1; continue; fi
    fd=${fds[$key]}
    cat <&"$fd" >"$out/$key.events.jsonl"
    exec {fd}<&-
    test -s "$out/$key.events.jsonl" || bad=1
done
printf '%s\n' "$bad" >"$out/capture.status"
exit "$bad"
