#!/bin/sh
set -eu

debt=scripts/allocation-test-debt

fail() {
    printf 'allocation-test-debt: %s\n' "$*" >&2
    exit 1
}

validate() {
    LC_ALL=C awk '
        !/^(apps|libs|tools)\/[a-zA-Z0-9][a-zA-Z0-9_.-]*$/ || ++seen[$0] != 1 {
            print "allocation-test-debt: invalid or duplicate entry: " $0
            failed = 1
        }
        END { exit failed }
    ' "$1" >&2
}

search() {
    if rg --no-config "$@" >/dev/null; then
        return 0
    else
        code=$?
    fi
    [ "$code" -eq 1 ] || fail "source search failed ($code)"
    return 1
}

scan() {
    [ -f "$debt" ] && [ ! -L "$debt" ] || fail "missing regular file $debt"
    validate "$debt"
    while IFS= read -r package || [ -n "$package" ]; do
        [ -d "$package" ] && [ ! -L "$package" ] || fail "unknown package $package"
    done < "$debt"

    for package in libs/* apps/* tools/*; do
        [ -d "$package" ] || continue
        search --glob '*.zig' --glob '!test*/**' \
            'std\.mem\.Allocator|\bgpa: Allocator|allocator: Allocator' "$package" || continue
        listed=0
        if grep -Fx "$package" "$debt" >/dev/null; then
            listed=1
        else
            [ "$?" -eq 1 ] || fail "cannot read $debt"
        fi
        if search --glob '*.zig' 'checkAllAllocationFailures\(|FailingAllocator' "$package"; then
            [ "$listed" = 0 ] || fail "$package has a test marker; remove it from $debt"
        else
            [ "$listed" = 1 ] || fail "$package allocates but has no test marker (docs/testing.md)"
        fi
    done
}

regular_debt_path() {
    case $1 in
        '100644 blob '*|'100755 blob '*) ;;
        *) fail "$2 does not contain a regular $debt" ;;
    esac
}

compare() {
    before=$(git rev-parse --verify --end-of-options "$1^{commit}") || fail "cannot resolve base $1"
    after=$(git rev-parse --verify HEAD) || fail "cannot resolve HEAD"
    before_path=$(git ls-tree "$before" -- "$debt") || fail "cannot inspect base tree"
    after_path=$(git ls-tree "$after" -- "$debt") || fail "cannot inspect HEAD tree"
    regular_debt_path "$after_path" HEAD

    temp=$(mktemp -d)
    trap 'rm -rf "$temp"' 0
    git show "$after:$debt" > "$temp/after" || fail "cannot read HEAD debt"
    validate "$temp/after"
    if [ -z "$before_path" ]; then
        echo 'allocation-test-debt: initial baseline'
        return
    fi

    regular_debt_path "$before_path" "$before"
    git show "$before:$debt" > "$temp/before" || fail "cannot read base debt"
    validate "$temp/before"
    added=$(awk 'FILENAME == ARGV[1] { old[$0] = 1; next } !($0 in old)' \
        "$temp/before" "$temp/after") || fail "cannot compare debt"
    [ -z "$added" ] || fail "new entries are not allowed:
$added"
    echo 'allocation-test-debt: no new entries'
}

case $#:${1-} in
    1:scan) scan ;;
    2:compare) compare "$2" ;;
    *) fail "usage: $0 scan | compare BASE" ;;
esac
