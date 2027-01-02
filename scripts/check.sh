#!/bin/sh
set -eu
cd "$(dirname "$0")/.."

check_no_match() {
    description=$1
    shift
    set +e
    found=$(rg -n "$@" 2>&1)
    code=$?
    set -e
    case $code in
        0)
            printf '%s\n' "$found" >&2
            printf 'check: %s\n' "$description" >&2
            exit 1
            ;;
        1) ;;
        *)
            printf '%s\n' "$found" >&2
            printf 'check: search failed\n' >&2
            exit 1
            ;;
    esac
}

set -- build.zig.zon
for f in libs/*/build.zig.zon tools/*/build.zig.zon vendor/*/build.zig.zon apps/*/build.zig.zon; do
    set -- "$@" "$f"
done

for f in libs/*/build.zig.zon; do
    if [ ! -f "${f%/*}/.development" ]; then
        echo "check: ${f%/*} is missing its development marker" >&2
        exit 1
    fi
done

check_no_match "libraries must not depend on apps/" \
    '\.path\s*=\s*"[./]*apps/' libs/*/build.zig.zon vendor/*/build.zig.zon

check_no_match "active packages must pin Zig 0.17.1" \
    '\.minimum_zig_version\s*=\s*"0\.(1[0-6]|[0-9])\.' "$@"
check_no_match "active package manifests must use local path dependencies" \
    '^\s*\.url\s*=' "$@"

sh scripts/ci/allocation-test-debt.sh scan

set +e
assets=$(rg --files -g '*.png' -g '*.svg' -g '*.jpg' -g '*.jpeg' -g '*.gif' -g '*.ico' libs tools support 2>&1)
code=$?
set -e
if [ $code -gt 1 ]; then
    printf '%s\n' "$assets" >&2
    echo "check: asset search failed" >&2
    exit 1
fi
brand=
for f in $assets; do
    case "$f" in
        */corpus/*) ;;
        *) brand="$brand $f" ;;
    esac
done
if [ -n "$brand" ]; then
    echo "check: brand image assets are excluded:$brand" >&2
    exit 1
fi

python3 -I ./scripts/test-zxsh-build-cache.py
python3 -I -B ./scripts/test-zxsh-experimental.py
# The policy runs without Git or network. Offline gates supply the pinned
# runtime before isolation; ordinary direct checks may bootstrap it here.
if [ -z "${BPOZ_DRIFT_XSH:-}" ]; then
    BPOZ_DRIFT_XSH=$(scripts/qualification-xsh.sh --runtime-path)
    export BPOZ_DRIFT_XSH
fi
case "$BPOZ_DRIFT_XSH" in /*) ;; *) echo 'check: BPOZ_DRIFT_XSH must be absolute' >&2; exit 1 ;; esac
tests/gates/linux/qualification-runtime.sh verify tests/gates/linux/qualification.xsh-runtime.lock "$BPOZ_DRIFT_XSH"
mkdir -p .work/tmp
TMPDIR=${TMPDIR:-"$PWD/.work/tmp"}
export TMPDIR
unset XSH_MODULE_PATH
"$BPOZ_DRIFT_XSH" scripts/test-zxsh-drift.xsh -- --policy
"$BPOZ_DRIFT_XSH" scripts/test-zxsh-checked-output.xsh
"$BPOZ_DRIFT_XSH" scripts/test-zxsh-reference-compare.xsh

set +e
donor_lines=$(python3 ./scripts/check-donors.py 2>&1)
code=$?
set -e
if [ "$code" -ne 0 ]; then
    printf '%s\n' "$donor_lines" >&2
    echo "check: donor record parsing failed" >&2
    exit 1
fi

while IFS="$(printf '\t')" read -r kind first second; do
    case "$kind" in
        error)
            printf 'check: %s\n' "$first" >&2
            exit 1
            ;;
        donor)
            if [ ! -d "$first" ]; then
                printf 'check: donor destination %s is missing\n' "$first" >&2
                exit 1
            fi
            if [ ! -f "$first/$second" ]; then
                printf 'check: donor destination %s lacks license %s\n' "$first" "$second" >&2
                exit 1
            fi
            if [ ! -f "$first/.donor" ]; then
                printf 'check: donor destination %s lacks its provenance entry\n' "$first" >&2
                exit 1
            fi
            ;;
        include)
            if [ ! -e "$first/$second" ]; then
                printf 'check: donor destination %s lacks recorded path %s\n' "$first" "$second" >&2
                exit 1
            fi
            ;;
    esac
done <<EOF
$donor_lines
EOF

echo "check: static gate passed"
