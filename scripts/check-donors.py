#!/usr/bin/env python3
"""Print donor provenance and marker records for scripts/check.sh."""

import hashlib
import json
from pathlib import Path

REQUIRED = (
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


def check_unmodified(destination: str, required: bool) -> None:
    """Compare an immutable snapshot with the SHA-256 list beside it, if any.

    The importer refuses symlinks, and none may appear later. Git records only
    whether a file is executable; the listed files aren't.
    """
    listing = Path(destination + ".sha256")
    if not listing.is_file():
        if required:
            print("error\tdonor snapshot {} lacks its list {}".format(destination, listing))
        return
    expected = {}
    for line in listing.read_text(encoding="utf-8").splitlines():
        digest, _, name = line.partition("  ")
        expected[name] = digest
    root = Path(destination)
    actual = {}
    for path in root.rglob("*"):
        name = path.relative_to(root).as_posix()
        if path.is_symlink():
            actual[name] = "symlink"
        elif path.is_file() and name != ".donor":
            if path.stat().st_mode & 0o100:
                actual[name] = "executable"
            else:
                actual[name] = hashlib.sha256(path.read_bytes()).hexdigest()
    for name in sorted(expected.keys() | actual.keys()):
        if expected.get(name) != actual.get(name):
            print(
                "error\tdonor snapshot file {}/{} differs from {}".format(
                    destination, name, listing
                )
            )


def main() -> None:
    try:
        record = json.loads(Path("provenance.json").read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as error:
        print("error\tprovenance.json could not be read: {}".format(error))
        return
    donors = record.get("donors")
    if not isinstance(donors, list):
        print("error\tprovenance.json has no donors array")
        raise SystemExit(0)
    declared = {}
    for donor in donors:
        if not isinstance(donor, dict):
            print("error\tdonor entry is not an object")
            continue
        for field in REQUIRED:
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
            check_unmodified(destination, donor.get("immutable") is True)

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


if __name__ == "__main__":
    main()
