#!/bin/sh
# External conformance lane: run one crash-point scenario and one terminal
# scenario against both Rust XSH and a Zig consumer, and judge the results
# with tools that are independent of both implementations.
set -eu

script_dir=$(unset CDPATH; cd "$(dirname "$0")" && pwd)
root=$(unset CDPATH; cd "$script_dir/.." && pwd)
cd "$root"

baseline=88c37ad65c5261e6b0ca11ace62347496119a425
work="$root/.work/tmp/conformance-drivers"
cases="$root/tests/conformance/cases/atomic_write"
pty_cases="$root/tests/conformance/cases/pty"
worlds_json="$root/tools/conformance/drivers/worlds_json.py"
fail=0

note() { printf 'conformance: %s\n' "$1"; }
need() {
  if [ "$1" -eq 0 ]; then note "PASS $2"; else note "FAIL $2"; fail=1; fi
}
trap 'note "interrupted by INT; removing partial scratch"; trap - INT TERM; rm -rf "$work"; kill -s INT "$$" 2>/dev/null || exit 1' INT
trap 'note "interrupted by TERM; removing partial scratch"; trap - INT TERM; rm -rf "$work"; kill -s TERM "$$" 2>/dev/null || exit 1' TERM

rm -rf "$work"
mkdir -p "$work/out"

note "building conformance drivers"
./zig build --build-file tools/conformance/build.zig conformance --prefix "$work/out" > "$work/build-tools.log" 2>&1 || {
  cat "$work/build-tools.log" >&2; exit 1;
}
note "building sideeye from the pinned snapshot"
./zig build --build-file tools/conformance/sideeye/build.zig --prefix "$work/sideeye" > "$work/build-sideeye.log" 2>&1 || {
  cat "$work/build-sideeye.log" >&2; exit 1;
}
sideeye="$work/sideeye/bin/sideeye"

xsh_bin=${XSH_BIN:-}
if [ -z "$xsh_bin" ]; then
  main_root=$(unset CDPATH; cd "$(git -C "$root" rev-parse --git-common-dir)/.." && pwd)
  for candidate in \
    "$main_root/.work/tmp/xsh-oracle/baseline/target/debug/xsh" \
    "$HOME/repos/laputa-systems/xsh/target/debug/xsh"
  do
    if [ -x "$candidate" ]; then
      repo_dir=$(dirname "$(dirname "$(dirname "$candidate")")")
      head_at=$(git -C "$repo_dir" rev-parse HEAD 2>/dev/null || printf '')
      if [ "$head_at" = "$baseline" ]; then
        xsh_bin=$candidate
        break
      fi
    fi
  done
fi
if [ -z "$xsh_bin" ]; then
  xsh_repo=${XSH_REPO:-"$HOME/repos/laputa-systems/xsh"}
  main_root=$(unset CDPATH; cd "$(git -C "$root" rev-parse --git-common-dir)/.." && pwd)
  xsh_worktree="$main_root/.work/tmp/xsh-oracle/baseline"
  if [ ! -x "$xsh_worktree/target/debug/xsh" ]; then
    note "building XSH at $baseline"
    git -C "$xsh_repo" worktree add --detach "$xsh_worktree" "$baseline" > "$work/xsh-build.log" 2>&1 ||
      { cat "$work/xsh-build.log" >&2; exit 1; }
    (cd "$xsh_worktree" && cargo build --locked -p xsh --bin xsh) >> "$work/xsh-build.log" 2>&1 ||
      { cat "$work/xsh-build.log" >&2; exit 1; }
  fi
  xsh_bin="$xsh_worktree/target/debug/xsh"
fi
xsh_dir=$(dirname "$(dirname "$(dirname "$xsh_bin")")")
xsh_head=$(git -C "$xsh_dir" rev-parse HEAD 2>/dev/null || printf '')
if [ "$xsh_head" != "$baseline" ]; then
  note "XSH binary is not at the pinned baseline: $xsh_bin"
  exit 1
fi

explore() {
  label=$1 mode=$2
  run="$work/$label-$mode"
  state="$run/state"
  captures="$run/captures"
  mkdir -p "$state" "$captures"
  printf 'k=1\n' > "$state/key.json"
  cp -R "$state" "$run/pre"

  if [ "$label" = xsh ]; then
    sed "s|@STATE@|$state|g" "$cases/xsh_$mode.xsh" > "$run/operation.xsh"
    operation="$xsh_bin $run/operation.xsh"
  else
    operation="$work/out/bin/atomic-consumer"
    [ "$mode" = broken ] && operation="$operation --broken"
  fi
  cat > "$run/sideeye.toml" <<EOF
[world]
state = "$state"

[define]
operation = "$operation"
check = "$cases/check-capture.sh"
EOF

  BPOZ_CAPTURE_DIR="$captures" BPOZ_CASES_DIR="$cases" \
    NO_COLOR=1 "$sideeye" explore --config "$run/sideeye.toml" \
    --no-oracle --allow-unverified --work "$run/work" > "$run/report.txt" 2>&1 || true

  post_state="$run/post-state"
  mkdir -p "$post_state"
  printf 'k=1\n' > "$post_state/key.json"
  if [ "$label" = xsh ]; then
    sed "s|@STATE@|$post_state|g" "$cases/xsh_$mode.xsh" > "$run/post.xsh"
    "$xsh_bin" "$run/post.xsh" > /dev/null 2>&1 || true
  elif [ "$mode" = broken ]; then
    BPOZ_STATE_DIR="$post_state" "$work/out/bin/atomic-consumer" --broken > /dev/null 2>&1 || true
  else
    BPOZ_STATE_DIR="$post_state" "$work/out/bin/atomic-consumer" > /dev/null 2>&1 || true
  fi

  python3 "$worlds_json" "$run/pre" "$post_state" "$captures" "$run/worlds.json"
}

verdict_of() {
  grep -E '^(PASS|FAIL|UNKNOWN|SETUP ERROR)' "$1/report.txt" | head -1 | cut -d' ' -f1
}
explored_of() {
  sed -n 's/^explored  *\([0-9][0-9]*\) worlds.*/\1/p' "$1/report.txt" | head -1
}
violations_of() {
  sed -n 's/^FAIL  *\([0-9][0-9]*\) of .*/\1/p' "$1/report.txt" | head -1
}

explore xsh atomic
explore zig atomic
explore xsh broken
explore zig broken

for label in xsh zig; do
  run="$work/$label-atomic"
  verdict=$(verdict_of "$run")
  explored=$(explored_of "$run")
  violations=$(violations_of "$run")
  if [ "$verdict" = PASS ] && [ "${explored:-0}" -gt 0 ] && [ -z "$violations" ]; then
    need 0 "$label atomic exploration: $verdict, $explored worlds, zero violations"
  else
    need 1 "$label atomic exploration: $verdict, $explored worlds, zero violations"
  fi

  judge_code=0
  "$work/out/bin/conformance-judge" "$run/worlds.json" > "$run/judge.txt" 2>&1 || judge_code=$?
  passed=$(sed -n 's/^summary: \([0-9][0-9]*\)\/\([0-9][0-9]*\) worlds passed.*/\1/p' "$run/judge.txt" | head -1)
  if [ "$judge_code" -eq 0 ] && [ "${passed:-0}" -gt 0 ]; then
    need 0 "$label atomic worlds judged independently: $judge_code, $passed passed"
  else
    need 1 "$label atomic worlds judged independently: $judge_code, $passed passed"
  fi

  run="$work/$label-broken"
  verdict=$(verdict_of "$run")
  violations=$(violations_of "$run")
  replay=$(find "$run/work/cases" -name '*.json' -type f 2>/dev/null | head -1)
  if [ "$verdict" = FAIL ] && [ "${violations:-0}" -gt 0 ] && [ -n "$replay" ]; then
    need 0 "$label seeded fault: $verdict, $violations violations, replayable case"
  else
    need 1 "$label seeded fault: $verdict, $violations violations, replayable case"
  fi

  judge_code=0
  "$work/out/bin/conformance-judge" "$run/worlds.json" > "$run/judge.txt" 2>&1 || judge_code=$?
  rejected=$(grep -c 'VIOLATION' "$run/judge.txt") || rejected=0
  if [ "$judge_code" -ne 0 ] && [ "$rejected" -gt 0 ]; then
    need 0 "$label broken consumer rejected by the judge: $rejected worlds"
  else
    need 1 "$label broken consumer rejected by the judge: $rejected worlds"
  fi
done

note "running ported PTY cases against both implementations"
pty_code=0
"$work/out/bin/pty-cases" "$xsh_bin" "$pty_cases" "$work/out/bin/pty-consumer" > "$work/pty.txt" 2>&1 || pty_code=$?
pty_summary=$(sed -n '/^summary: .*PTY cases passed$/p' "$work/pty.txt" | head -1)
if [ "$pty_code" -eq 0 ] && [ -n "$pty_summary" ]; then
  need 0 "PTY cases: $pty_summary"
else
  need 1 "PTY cases: $pty_summary"
fi
[ "$pty_code" -eq 0 ] || cat "$work/pty.txt" >&2

if [ "$fail" -eq 0 ]; then
  note "all conformance lanes passed"
else
  note "one or more conformance lanes failed (details under $work)"
fi
exit "$fail"
