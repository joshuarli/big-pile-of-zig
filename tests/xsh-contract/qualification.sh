#!/bin/sh
set -eu

executed_count() {
    awk '
        /^testingx: [0-9]+ passed, [0-9]+ failed/ {
            count += $2 + $4
            next
        }
        /^[0-9]+ of [0-9]+ tests? passed/ { count += $3 }
        /^[[:space:]]*\+- run test [0-9]+ pass \([0-9]+ total\)/ { count += $4 }
        /not-run \(/ { not_run++ }
        END {
            total = count - not_run
            if (total < 0) total = 0
            print total
        }
    ' "$1"
}

not_run_count() {
    awk '/not-run \(/ { count++ } END { print count + 0 }' "$1"
}

host_target() {
    os=$(uname -s)
    arch=$(uname -m)
    case "$os:$arch" in
        Darwin:arm64 | Darwin:aarch64) printf 'macos-aarch64\n' ;;
        Darwin:x86_64) printf 'macos-x86_64\n' ;;
        Linux:x86_64 | Linux:amd64) printf 'linux-x86_64\n' ;;
        Linux:aarch64 | Linux:arm64) printf 'linux-aarch64\n' ;;
        *) printf 'unknown\n' ;;
    esac
}

target_applies() {
    case "$1" in
        any) return 0 ;;
        "$2") return 0 ;;
        linux)
            case "$2" in
                linux-*) return 0 ;;
            esac
            ;;
        macos)
            case "$2" in
                macos-*) return 0 ;;
            esac
            ;;
    esac
    return 1
}

capability_available() {
    case "$1" in
        none) return 0 ;;
        docker) [ "${BPOZ_CAP_DOCKER:-0}" = 1 ] ;;
        sandbox_exec) [ "${BPOZ_CAP_SANDBOX_EXEC:-0}" = 1 ] ;;
        posix_acl) [ "${BPOZ_CAP_POSIX_ACL:-0}" = 1 ] ;;
        non_utf8_name) [ "${BPOZ_CAP_NON_UTF8_NAME:-0}" = 1 ] ;;
        *) return 1 ;;
    esac
}

case_status() {
    row=$1
    log=${2:-}
    target_host=${3:-}
    [ -n "$target_host" ] || target_host=$(host_target)

    IFS='	' read -r case_path origin module target capability mode profile <<EOF
$row
EOF
    if [ -z "$case_path" ] || [ -z "$origin" ] || [ -z "$module" ] || [ -z "$mode" ] || [ -z "$profile" ]; then
        printf 'invalid\n'
        return 1
    fi
    if ! target_applies "$target" "$target_host"; then
        printf 'skipped-target\n'
        return 0
    fi
    if [ -z "$log" ] || [ ! -f "$log" ]; then
        if [ "$module" = '-' ]; then
            printf 'missing-runner\n'
        else
            printf 'no-execution\n'
        fi
        return 1
    fi
    if [ "$module" = '-' ]; then
        if [ "$mode" = fixture ]; then
            if rg -Fq "ok $case_path" "$log"; then
                printf 'passed\n'
                return 0
            fi
            printf 'fixture-missing\n'
            return 1
        fi
        printf 'missing-runner\n'
        return 1
    fi
    if ! capability_available "$capability"; then
        if [ "$profile" = required ]; then
            printf 'unavailable\n'
            return 1
        fi
        printf 'skipped-capability\n'
        return 0
    fi
    if [ "$mode" = fixture ]; then
        if rg -Fq "ok $case_path" "$log"; then
            printf 'passed\n'
            return 0
        fi
        printf 'fixture-missing\n'
        return 1
    fi
    if rg -q '^testingx: [0-9]+ passed, [1-9][0-9]* failed' "$log" || rg -q '^error:' "$log"; then
        printf 'failed\n'
        return 1
    fi
    if [ "$(executed_count "$log")" -le 0 ]; then
        printf 'no-execution\n'
        return 1
    fi
    if ! rg -Fq "xsh-contract: case $case_path pass" "$log"; then
        printf 'case-not-executed\n'
        return 1
    fi
    printf 'passed\n'
}

command=${1:-}
[ -n "$command" ] || {
    printf 'qualification: command required\n' >&2
    exit 2
}
shift
case "$command" in
    executed-count) executed_count "$1" ;;
    not-run-count) not_run_count "$1" ;;
    host-target) host_target ;;
    case-status) case_status "${1:-}" "${2:-}" "${3:-}" ;;
    *)
        printf 'qualification: unknown command: %s\n' "$command" >&2
        exit 2
        ;;
esac
