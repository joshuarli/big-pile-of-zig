#!/bin/sh
# Record or verify executable XSH behavior observations for contract cases.
set -eu

usage() {
  printf '%s\n' \
    'usage: scripts/xsh-oracle.sh [record|check] [CASE_DIR ...]' \
    '' \
    'CASE_DIR is tests/xsh-contract/<lib>/<case>, a path under the repository,' \
    'or an absolute path. With no CASE_DIR, every case is used. The default' \
    'mode is check: it reruns each probe and compares the generated' \
    'expected.zon with the committed file byte for byte. record rewrites' \
    'the committed expected.zon files.' \
    '' \
    'XSH_ORACLE_REVISION selects the XSH revision (default: the foundation' \
    'oracle). record refuses any other revision; check against another' \
    'revision reports which cases still reproduce there.'
}

die() {
  printf 'xsh-oracle: %s\n' "$1" >&2
  exit 1
}

script_dir=$(unset CDPATH; cd "$(dirname "$0")" && pwd)
root=$(unset CDPATH; cd "$script_dir/.." && pwd)
cases_root="$root/tests/xsh-contract"
xsh_repo=${XSH_REPO:-"$HOME/repos/laputa-systems/xsh"}
foundation=88c37ad65c5261e6b0ca11ace62347496119a425
baseline=${XSH_ORACLE_REVISION:-$foundation}
case $baseline in
  *[!0-9a-f]*|'') die "XSH_ORACLE_REVISION must be a full lowercase commit id" ;;
esac
[ "${#baseline}" -eq 40 ] || die "XSH_ORACLE_REVISION must be a full commit id"
scratch="$root/.work/tmp/xsh-oracle"
if [ "$baseline" = "$foundation" ]; then
  worktree="$scratch/baseline"
else
  worktree="$scratch/rev-$baseline"
fi
build_log="$scratch/build.log"

mode=check
case ${1-} in
  record|check)
    mode=$1
    shift
    ;;
  -h|--help)
    usage
    exit 0
    ;;
  '')
    ;;
  *)
    usage >&2
    die "unknown argument: $1"
    ;;
esac

hex_file() {
  hex_bytes=$(od -An -v -tx1 "$1") || return 1
  printf '%s' "$hex_bytes" | tr -d ' \n'
}

zon_field_origin() {
  sed -n 's/^[[:space:]]*\.origin[[:space:]]*=[[:space:]]*"\([^"]*\)"[[:space:]]*,[[:space:]]*$/\1/p' "$1"
}

zon_effects() {
  effect_lines=$(sed -n 's/^[[:space:]]*"\([^"]*\)"[[:space:]]*,[[:space:]]*$/\1/p' "$1") || return 1
  printf '%s\n' "$effect_lines" | LC_ALL=C sort
}

if [ "$mode" = record ] && [ "$baseline" != "$foundation" ]; then
  die "record only writes observations at the foundation oracle $foundation"
fi

if [ ! -d "$xsh_repo/.git" ] && [ ! -f "$xsh_repo/.git" ]; then
  die "XSH repository not found: $xsh_repo"
fi

mkdir -p "$scratch"
if [ ! -f "$worktree/.git" ]; then
  git -C "$xsh_repo" worktree add --detach "$worktree" "$baseline" >"$build_log" 2>&1 ||
    die "cannot create baseline worktree (see $build_log)"
fi
head=$(git -C "$worktree" rev-parse HEAD 2>/dev/null) ||
  die "baseline worktree is not a git worktree: $worktree"
[ "$head" = "$baseline" ] ||
  die "baseline worktree is at $head, expected $baseline"

# Another revision uses the verification profile that XSH's own suite and
# scripts/zxsh-parity.py build, so one build serves all three.
host=$(rustc -vV | sed -n 's/^host: //p')
if [ "$baseline" = "$foundation" ]; then
  case "$host" in
    *-unknown-linux-musl)
      # Explicitly select the native target, even on the same musl host.
      # Target static-CRT/ABI flags must not reach the host proc macros.
      # Preserve the foundation's debug profile and recorded source revision.
      build_xsh() {
        cargo build --locked --target "$host" -p xsh --bin xsh
      }
      xsh_bin="$worktree/target/$host/debug/xsh"
      ;;
    *)
      build_xsh() {
        cargo build --locked -p xsh --bin xsh
      }
      xsh_bin="$worktree/target/debug/xsh"
      ;;
  esac
else
  build_xsh() {
    cargo build --locked --profile verification --target "$host" -p xsh --bin xsh
  }
  xsh_bin="$worktree/target/$host/verification/xsh"
fi
if ! (cd "$worktree" && build_xsh >"$build_log" 2>&1); then
  cat "$build_log" >&2
  die "cargo build failed at $baseline (see $build_log)"
fi
[ -x "$xsh_bin" ] || die "XSH binary not found: $xsh_bin"

registry="$cases_root/registry.tsv"
[ -f "$registry" ] || die "qualification registry not found: $registry"
registry_index="$scratch/registry-index.tsv"
awk -F '\t' '{ print $1 "\t" $2 "\t" $6 "\t" $7 }' "$registry" > "$registry_index"
fixture_cases=$(awk -F '\t' '$3 == "fixture" { count++ } END { print count + 0 }' "$registry_index")
behavior_cases=$(awk -F '\t' '$3 == "behavior" { count++ } END { print count + 0 }' "$registry_index")

selected=$#
if [ "$selected" -eq 0 ]; then
  set --
  while IFS='	' read -r case_path _origin _module _target _capability _mode _profile; do
    set -- "$@" "$cases_root/$case_path"
  done < "$registry"
fi
[ "$#" -gt 0 ] || die "no contract cases found under $cases_root"

failures=0
executed=0
skipped_target=0
needs_environment=0
for argument in "$@"; do
  case $argument in
    /*) case_dir=$argument ;;
    *) case_dir="$root/$argument" ;;
  esac
  [ -d "$case_dir" ] || die "case directory not found: $case_dir"
  [ -f "$case_dir/case.zon" ] || die "missing case.zon: $case_dir"
  [ -f "$case_dir/probe.xsh" ] || die "missing probe.xsh: $case_dir"
  [ -d "$case_dir/inputs" ] || die "missing inputs directory: $case_dir"

  case_spec="$case_dir/case.zon"
  origin=$(zon_field_origin "$case_spec")
  [ -n "$origin" ] || die "missing .origin in $case_spec"
  case $origin in
    *[!A-Za-z0-9_.:/+@-]*) die "unsupported origin spelling: $origin" ;;
  esac
  effects=$(zon_effects "$case_spec")

  relative=${case_dir#"$cases_root"/}
  lib=${relative%%/*}
  name=${relative##*/}
  case $relative in
    *[!A-Za-z0-9._/-]*) die "unsupported case directory name: $relative" ;;
  esac
  registered=$(awk -F '\t' -v key="$relative" '$1 == key { print $2 "\t" $3 "\t" $4; exit }' "$registry_index")
  [ -n "$registered" ] || die "case is absent from the qualification registry: $relative"
  registered_origin=${registered%%	*}
  registered_rest=${registered#*	}
  registered_mode=${registered_rest%%	*}
  registered_profile=${registered_rest##*	}
  [ "$origin" = "$registered_origin" ] ||
    die "registry origin mismatch for $relative: $registered_origin"
  if [ "$relative" = rootfs/metadata-sparse-copy-linux ] &&
    { [ "$(uname -s):$(uname -m)" != Linux:x86_64 ] || [ "$host" != x86_64-unknown-linux-musl ]; }; then
    printf 'skipped-target %s\n' "$relative"
    skipped_target=$((skipped_target + 1))
    continue
  fi
  if [ "$registered_mode" = behavior ] && [ "$registered_profile" = required ] &&
    [ -f "$case_dir/expected.zon" ] && grep -Fq '6e6f742d72756e3a' "$case_dir/expected.zon"; then
    die "required behavior case compares a fixed not-run marker: $relative"
  fi

  run_dir="$scratch/run/$relative"
  rm -rf "$run_dir"
  mkdir -p "$run_dir/inputs" "$run_dir/effects"
  cp "$case_dir/probe.xsh" "$run_dir/probe.xsh"
  cp -R "$case_dir/inputs/." "$run_dir/inputs/"
  if [ -f "$case_dir/links.tsv" ]; then
    while IFS=$(printf '\t') read -r link_path link_target; do
      ln -s "$link_target" "$run_dir/inputs/$link_path"
    done <"$case_dir/links.tsv"
  fi

  for effect in $effects; do
    [ -n "$effect" ] || die "empty effect path in $case_spec"
    case $effect in
      /*|*..*|*' '*|*'"'*|*\\*) die "unsupported effect path: $effect" ;;
    esac
    case $effect in
      */*) mkdir -p "$run_dir/${effect%/*}" ;;
    esac
  done

  (
    cd "$run_dir"
    if "$xsh_bin" probe.xsh >stdout 2>stderr; then
      printf '0\n' >status
    else
      printf '%s\n' "$?" >status
    fi
  )
  status=$(cat "$run_dir/status")
  case $status in
    ''|*[!0-9]*) die "bad exit status recorded for $lib/$name" ;;
  esac

  if [ "$relative" = rootfs/metadata-sparse-copy-linux ] && [ "$status" -eq 0 ] &&
    [ "$(sed -n 1p "$run_dir/stdout")" = false ]; then
    printf 'needs_environment %s (Rust observed no source data gap)\n' "$relative"
    needs_environment=$((needs_environment + 1))
    continue
  fi
  executed=$((executed + 1))
  stdout_hex=$(hex_file "$run_dir/stdout")
  sed "s|$xsh_bin|<xsh-bin>|g" "$run_dir/stderr" > "$run_dir/stderr.normalized"
  stderr_hex=$(hex_file "$run_dir/stderr.normalized")
  {
    printf '.{\n'
    printf '    .origin = "%s",\n' "$origin"
    printf '    .status = %s,\n' "$status"
    printf '    .stdout_hex = "%s",\n' "$stdout_hex"
    printf '    .stderr_hex = "%s",\n' "$stderr_hex"
    printf '    .effects = .{\n'
    for effect in $effects; do
      [ -f "$run_dir/$effect" ] ||
        die "listed effect was not created: $lib/$name/$effect"
      effect_hex=$(hex_file "$run_dir/$effect")
      printf '        .{ .path = "%s", .content_hex = "%s" },\n' \
        "$effect" "$effect_hex"
    done
    printf '    },\n'
    printf '}\n'
  } >"$run_dir/expected.zon"

  if [ "$mode" = record ]; then
    cp "$run_dir/expected.zon" "$case_dir/expected.zon"
    printf 'recorded %s/%s (status %s)\n' "$lib" "$name" "$status"
  elif cmp -s "$run_dir/expected.zon" "$case_dir/expected.zon"; then
    printf 'ok %s/%s\n' "$lib" "$name"
  else
    printf 'MISMATCH %s/%s\n' "$lib" "$name" >&2
    diff -u "$case_dir/expected.zon" "$run_dir/expected.zon" >&2 || :
    failures=$((failures + 1))
  fi
done

if [ "$failures" -ne 0 ]; then
  die "$failures case(s) did not reproduce their committed observation"
fi
if [ "$selected" -gt 0 ] && [ "$((skipped_target + needs_environment))" -ne 0 ]; then
  die "explicitly requested observation was not measured"
fi
if [ "$((skipped_target + needs_environment))" -ne 0 ]; then
  printf 'xsh-oracle: skipped-target=%s; needs_environment=%s\n' "$skipped_target" "$needs_environment"
fi
action=verified
[ "$mode" = record ] && action=recorded
printf 'xsh-oracle: %s: %s case(s) %s at %s\n' \
  "$mode" "$executed" "$action" "$baseline"
printf 'xsh-oracle: fixture-validation cases=%s; behavior-runner cases=%s; registry=%s\n' \
  "$fixture_cases" "$behavior_cases" "$registry"
