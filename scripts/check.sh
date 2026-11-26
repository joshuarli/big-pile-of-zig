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
for f in libs/*/build.zig.zon tools/*/build.zig.zon vendor/*/build.zig.zon; do
    set -- "$@" "$f"
done

for f in libs/*/build.zig.zon; do
    if [ ! -f "${f%/*}/.development" ]; then
        echo "check: ${f%/*} is missing its development marker" >&2
        exit 1
    fi
done

check_no_match "active packages must pin Zig 0.17.1" \
    '\.minimum_zig_version\s*=\s*"0\.(1[0-6]|[0-9])\.' "$@"
check_no_match "active package manifests must use local path dependencies" \
    '^\s*\.url\s*=' "$@"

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

set +e
donor_lines=$(python3 - <<'PY'
import json
from pathlib import Path

record = json.loads(Path("provenance.json").read_text(encoding="utf-8"))
donors = record.get("donors")
required = (
    "name",
    "url",
    "commit",
    "license",
    "notices",
    "destination",
    "included_paths",
    "excluded_paths",
    "fixture_budget",
)
if not isinstance(donors, list):
    print("error\tprovenance.json has no donors array")
    raise SystemExit(0)
declared = {}
for donor in donors:
    if not isinstance(donor, dict):
        print("error\tdonor entry is not an object")
        continue
    for field in required:
        if field not in donor:
            print("error\tdonor entry lacks {}".format(field))
            break
    else:
        license_info = donor["license"]
        license_file = (
            license_info.get("file") if isinstance(license_info, dict) else None
        )
        destination = donor["destination"]
        if not isinstance(destination, str) or not isinstance(license_file, str):
            print("error\tdonor destination or license file is invalid")
            continue
        if not isinstance(donor.get("included_paths"), list):
            print("error\tdonor included_paths is not an array")
            continue
        declared[destination] = donor
        print("donor\t{}\t{}".format(destination, license_file))
        for path in donor["included_paths"]:
            print("include\t{}\t{}".format(destination, path))

for root in ("libs", "tools", "support", "vendor"):
    for marker in Path(root).rglob(".donor"):
        destination = marker.parent.as_posix()
        lines = marker.read_text(encoding="utf-8").splitlines()
        if len(lines) != 1 or len(lines[0].split()) != 2:
            print(
                "error\t{}/.donor is not a single name-and-commit line".format(
                    destination
                )
            )
            continue
        name, commit = lines[0].split()
        donor = declared.get(destination)
        if donor is None:
            print(
                "error\tdonor destination {} has no provenance entry".format(
                    destination
                )
            )
        elif donor.get("name") != name or donor.get("commit") != commit:
            print(
                "error\tdonor destination {} marker disagrees with provenance".format(
                    destination
                )
            )
PY
)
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
