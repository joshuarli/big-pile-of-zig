#!/bin/sh
# Exercise the real CLI's distance policy with fixed Git responses, without Git.
set -eu
root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd -P)
[ "$#" -eq 1 ] || { echo 'usage: test-zxsh-drift-policy.sh PINNED_XSH' >&2; exit 2; }
runtime=$1
case "$runtime" in /*) ;; *) echo 'runtime must be absolute' >&2; exit 2 ;; esac
scratch=$(mktemp -d "${TMPDIR:?set TMPDIR}/drift-policy.XXXXXXXX")
trap 'rm -rf "$scratch"' EXIT
trap 'exit 1' HUP INT TERM
mkdir -p "$scratch/bin"
cat > "$scratch/bin/git" <<'GIT'
#!/bin/sh
case "$3" in
    rev-parse)
        case "$6" in
            'base^{commit}') printf '%s\n' "$DRIFT_PIN" ;;
            'head^{commit}') printf '%s\n' "$DRIFT_HEAD" ;;
            *) exit 97 ;;
        esac ;;
    merge-base) printf '%s\n' "$DRIFT_MERGE" ;;
    rev-list) printf '%s\n' "$DRIFT_COUNT" ;;
    *) exit 97 ;;
esac
GIT
chmod +x "$scratch/bin/git"
DRIFT_PIN=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
DRIFT_HEAD=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
export DRIFT_PIN DRIFT_HEAD
XSH_REPO=$scratch
PATH="$scratch/bin:$PATH"
export XSH_REPO PATH
case_run() {
    DRIFT_MERGE=$1 DRIFT_COUNT=$2
    export DRIFT_MERGE DRIFT_COUNT
    status=0
    "$runtime" "$root/scripts/zxsh-drift.xsh" -- --check-distance --base base --head head > "$scratch/out" 2> "$scratch/err" || status=$?
    [ "$status" -eq "$3" ] || { echo "distance $2: status $status, expected $3" >&2; exit 1; }
    printf '%s' "$4" > "$scratch/expected-out"
    printf '%s' "$5" > "$scratch/expected-err"
    cmp "$scratch/expected-out" "$scratch/out"
    cmp "$scratch/expected-err" "$scratch/err"
}
case_run "$DRIFT_PIN" 0 0 "$DRIFT_PIN..$DRIFT_HEAD 0 commits
" ''
case_run "$DRIFT_PIN" 249 0 "$DRIFT_PIN..$DRIFT_HEAD 249 commits
" ''
case_run "$DRIFT_PIN" 250 1 "$DRIFT_PIN..$DRIFT_HEAD 250 commits
" 'zxsh-drift: error: 250-commit review threshold reached. Run the full comparison and qualify a new target
'
case_run "$DRIFT_HEAD" 0 1 '' "zxsh-drift: error: $DRIFT_PIN is not an ancestor of $DRIFT_HEAD. Inspect XSH history before retargeting
"
echo 'test-zxsh-drift-policy: four fixed Git controls passed'
