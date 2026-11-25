#!/bin/sh
# Fast offline static gate: package boundaries, compiler pin, excluded assets.
set -eu
cd "$(dirname "$0")/.."

if rg -n '\.minimum_zig_version\s*=\s*"0\.(1[0-6]|[0-9])\.' \
    build.zig.zon libs/*/build.zig.zon tools/*/build.zig.zon vendor/*/build.zig.zon; then
    echo "check: active packages must pin Zig 0.17.1" >&2
    exit 1
fi

if rg -n '^\s*\.url\s*=' \
    build.zig.zon libs/*/build.zig.zon tools/*/build.zig.zon vendor/*/build.zig.zon; then
    echo "check: active package manifests must use local path dependencies" >&2
    exit 1
fi

brand=$(rg --files -g '*.png' -g '*.svg' -g '*.jpg' -g '*.jpeg' -g '*.gif' -g '*.ico' \
    libs tools support | rg -v '/corpus/' || true)
if [ -n "$brand" ]; then
    echo "check: brand image assets are excluded:" >&2
    echo "$brand" >&2
    exit 1
fi

echo "check: static gate passed"
