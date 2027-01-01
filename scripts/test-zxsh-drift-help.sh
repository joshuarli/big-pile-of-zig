#!/bin/sh
# Differential controls for successful empty and failed xsht help pages.
set -eu
root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd -P)
[ "$#" -eq 1 ] || { echo 'usage: test-zxsh-drift-help.sh PINNED_XSH' >&2; exit 2; }
runtime=$1
case "$runtime" in /*) ;; *) echo 'runtime must be absolute' >&2; exit 2 ;; esac
mkdir -p "$root/.work/tmp/xsh-oracle"
tmp=$(mktemp -d "$root/.work/tmp/drift-help.XXXXXXXX")
left=
right=
cleanup() {
    [ -z "$left" ] || rm -rf -- "$left"
    [ -z "$right" ] || rm -rf -- "$right"
    rm -rf -- "$tmp"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
export TMPDIR="$root/.work/tmp"
repo=$tmp/repo
git init -q "$repo"
# The unique scratch name makes concurrent fixture revisions independent.
{
    printf 'commit refs/heads/upstream\ncommitter Test <test@example.org> 1000000000 +0000\ndata %s\n%s\n\n' "${#tmp}" "$tmp"
    printf 'commit refs/heads/upstream\ncommitter Test <test@example.org> 1000000001 +0000\ndata 4\nnext\n\n'
} | git -C "$repo" fast-import --quiet
base=$(git -C "$repo" rev-parse upstream~1)
head=$(git -C "$repo" rev-parse upstream)
left="$root/.work/tmp/xsh-oracle/rev-$base"
right="$root/.work/tmp/xsh-oracle/rev-$head"
if [ -e "$left" ] || [ -e "$right" ]; then
    left= right=
    echo 'fixture oracle path already exists' >&2
    exit 1
fi
case "$(uname -s):$(uname -m)" in
    Linux:x86_64) triple=x86_64-unknown-linux-musl ;;
    Linux:aarch64|Linux:arm64) triple=aarch64-unknown-linux-musl ;;
    Darwin:arm64) triple=aarch64-apple-darwin ;;
    *) echo 'unsupported fixture host' >&2; exit 1 ;;
esac
for spec in "$base:$left" "$head:$right"; do
    revision=${spec%%:*}
    tree=${spec#*:}
    git clone -q --no-checkout "$repo" "$tree"
    git -C "$tree" checkout -q --detach "$revision"
    bin="$tree/target/$triple/verification"
    mkdir -p "$bin"
    cat > "$bin/xsht" <<'ORACLE'
#!/bin/sh
case "$1:$2" in
    test:--list-json) printf '[]\n' ;;
    --help:) printf 'common — description\n' ;;
    help:common) [ ! -f .fail-help ] || exit 1 ;;
    api:summary) printf '{"modules":[{"name":"m","functions":[]}]}\n' ;;
    api:--stdin) printf '{"matches":[{"id":"module:m"}]}\n' ;;
    *) exit 1 ;;
esac
ORACLE
    chmod +x "$bin/xsht"
done
export XSH_REPO="$repo"
compare() {
    python3 -I "$root/scripts/zxsh-drift.py" --base "$base" --head "$head" --json > "$tmp/python"
    "$runtime" "$root/scripts/zxsh-drift.xsh" -- --base "$base" --head "$head" --json > "$tmp/xsh"
    cmp "$tmp/python" "$tmp/xsh"
    python3 -I - "$tmp/xsh" "$1" <<'PY'
import json, sys
with open(sys.argv[1], encoding='utf-8') as f:
    changed = json.load(f)['xsht']['help_changed']
assert changed == ([] if sys.argv[2] == 'matching' else ['common']), changed
PY
    printf 'drift help %s control passed\n' "$1"
}
compare matching
: > "$right/.fail-help"
compare mismatched
rm "$right/.fail-help"
: > "$left/.fail-help"
compare mismatched
