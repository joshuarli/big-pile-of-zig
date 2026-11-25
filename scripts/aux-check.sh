#!/bin/sh
set -eu

usage() {
    cat >&2 <<'HELP'
Usage: scripts/aux-check.sh --allow-fetch LANE

Lanes:
  compress-competitors   Acquire pinned compression competitor sources
  encoding-bench         Build the encoding benchmark driver
  encoding-comptime      Test the compile-time decoder prototype
  utf-bench              Build the UTF benchmark tools
  tls-nonblocking        Test the nonblocking TLS integration
  tls-std                Test the std.Io TLS integration
  tls-ktls               Test the Linux kernel TLS integration

Each lane allows Zig to fetch and verify the pinned auxiliary dependencies.
HELP
}

if [ "$#" -eq 1 ] && [ "$1" = '--help' ]; then
    usage
    exit 0
fi
if [ "$#" -ne 2 ] || [ "$1" != '--allow-fetch' ]; then
    usage
    exit 2
fi

lane=$2
case "$lane" in
    compress-competitors) build_root=libs/compress/bench; step=bench-vendor ;;
    encoding-bench) build_root=libs/encoding/bench; step=install ;;
    encoding-comptime) build_root=libs/encoding/bench/comptime; step='test' ;;
    utf-bench) build_root=libs/utf/bench; step=install ;;
    tls-nonblocking|tls-std|tls-ktls) build_root="libs/tls/integrations/$lane"; step='test' ;;
    *) usage; exit 2 ;;
esac

if [ "$lane" = 'tls-ktls' ]; then
    os=$(uname -s)
    if [ "$os" != Linux ]; then
        echo 'aux-check: tls-ktls requires a Linux host with kernel TLS support' >&2
        exit 2
    fi
fi
case "$lane" in
    tls-*)
        if ! openssl_version=$(openssl version 2>/dev/null); then
            echo 'aux-check: TLS tests require OpenSSL on PATH' >&2
            exit 2
        fi
        case "$openssl_version" in
            'OpenSSL '*) ;;
            *) echo 'aux-check: TLS tests require OpenSSL on PATH' >&2; exit 2 ;;
        esac
        ;;
esac

script_dir=$(dirname "$0")
repo=$(CDPATH='' cd "$script_dir/.." && pwd -P)
cd "$repo/$build_root"

printf 'aux-check: fetching pinned prerequisites for %s\n' "$lane"
if ! "$repo/zig" build --fetch=all; then
    printf 'aux-check: prerequisite fetch failed for %s\n' "$lane" >&2
    exit 1
fi
printf 'aux-check: running %s in %s\n' "$step" "$build_root"
exec "$repo/zig" build "$step" --summary all
