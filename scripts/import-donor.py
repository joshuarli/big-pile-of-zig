#!/usr/bin/env python3
"""Fetch a pinned donor snapshot and copy only its recorded paths.

Usage: python3 ./scripts/import-donor.py <donor name in provenance.json>
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import shutil
import stat
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PROVENANCE = os.path.join(ROOT, "provenance.json")
IMPORTS = os.path.join(ROOT, ".work", "imports")
MARKER = ".donor"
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
DESTINATION_ROOTS = ("libs/", "tools/", "support/", "vendor/")
SAFE_CLONE_KEY = re.compile(r"[A-Za-z0-9][A-Za-z0-9._-]*\Z")
SHA256 = re.compile(r"[0-9a-f]{64}\Z")
COMMIT = re.compile(r"[0-9a-f]{40}\Z")


def fail(message: str) -> None:
    print("import-donor: " + message, file=sys.stderr)
    raise SystemExit(1)


def git(args: list[str], cwd: str | None = None, check: bool = True) -> str | None:
    result = subprocess.run(
        ["git", *args], cwd=cwd, capture_output=True, text=True, check=False
    )
    if result.returncode != 0:
        if check:
            detail = result.stderr.strip() or result.stdout.strip()
            fail("git {} failed: {}".format(args[0], detail))
        return None
    return result.stdout


def relative_path(value: object, field: str) -> str:
    if not isinstance(value, str) or not value or "\0" in value:
        fail("{} must be a nonempty path".format(field))
    if os.path.isabs(value) or ".." in value.split("/"):
        fail("{} must be a relative path inside the donor: {!r}".format(field, value))
    return value


def load_donor(name: str) -> dict:
    with open(PROVENANCE, encoding="utf-8") as stream:
        record = json.load(stream)
    donors = record.get("donors")
    if not isinstance(donors, list):
        fail("provenance.json has no donors array")
    for donor in donors:
        if isinstance(donor, dict) and donor.get("name") == name:
            break
    else:
        fail("no provenance entry for donor {!r}".format(name))
    for field in REQUIRED:
        if field not in donor:
            fail("donor {!r} lacks the {!r} field".format(name, field))
    if not isinstance(donor["url"], str) or not donor["url"]:
        fail("donor url must be a nonempty string")
    if not isinstance(donor["commit"], str) or not COMMIT.fullmatch(donor["commit"]):
        fail("donor commit must be a 40-character lowercase git object id")
    for field in ("notices", "included_paths", "excluded_paths"):
        if not isinstance(donor[field], list):
            fail("donor {} must be an array".format(field))
    license_info = donor["license"]
    if not isinstance(license_info, dict):
        fail("donor license must be an object")
    relative_path(license_info.get("file"), "license.file")
    if not isinstance(license_info.get("sha256"), str) or not SHA256.fullmatch(
        license_info["sha256"]
    ):
        fail("license.sha256 must be a 64-character lowercase hex digest")
    for path in donor["notices"]:
        relative_path(path, "notices entry")
    for path in donor["included_paths"]:
        relative_path(path, "included_paths entry")
    for path in donor["excluded_paths"]:
        relative_path(path.rstrip("/"), "excluded_paths entry")
    destination = relative_path(donor["destination"], "destination")
    if not destination.startswith(DESTINATION_ROOTS):
        fail("destination must live under libs/, tools/, support/ or vendor/")
    budget = donor["fixture_budget"]
    if not isinstance(budget, dict):
        fail("fixture_budget must be an object")
    if not isinstance(budget.get("max_bytes"), int) or isinstance(
        budget["max_bytes"], bool
    ):
        fail("fixture_budget.max_bytes must be an integer")
    if budget["max_bytes"] < 0:
        fail("fixture_budget.max_bytes must not be negative")
    if not isinstance(budget.get("paths"), list):
        fail("fixture_budget.paths must be an array")
    for path in budget["paths"]:
        relative_path(path, "fixture_budget.paths entry")
    return donor


def fetch(donor: dict) -> str:
    key = donor["name"].rsplit("/", 1)[-1]
    if not SAFE_CLONE_KEY.fullmatch(key):
        fail("donor name must end in a simple repository name: {!r}".format(key))
    clone = os.path.join(IMPORTS, key)
    os.makedirs(IMPORTS, exist_ok=True)
    if not os.path.isdir(clone):
        git(["init", "-q", clone])
    if not os.path.isdir(os.path.join(clone, ".git")):
        fail("{} is not a git clone".format(clone))
    origin = git(["-C", clone, "config", "remote.origin.url"], check=False)
    if origin is None:
        git(["-C", clone, "remote", "add", "origin", donor["url"]])
    elif origin.strip() != donor["url"]:
        fail(
            "clone origin is {!r}, expected {!r}".format(origin.strip(), donor["url"])
        )
    commit = donor["commit"]
    if git(["-C", clone, "cat-file", "-e", commit + "^{commit}"], check=False) is None:
        git(["-C", clone, "fetch", "--depth", "1", "origin", commit])
    git(["-C", clone, "reset", "--hard", "--quiet", commit])
    git(["-C", clone, "clean", "-fdq"])
    head = git(["-C", clone, "rev-parse", "HEAD"])
    if head is None or head.strip() != commit:
        fail("clone is not at the pinned commit {}".format(commit))
    return clone


def verify_source(donor: dict, clone: str) -> int:
    license_file = donor["license"]["file"]
    source = os.path.join(clone, license_file)
    if not os.path.isfile(source):
        fail("donor license {} is missing at the pinned commit".format(license_file))
    with open(source, "rb") as stream:
        actual = hashlib.sha256(stream.read()).hexdigest()
    expected = donor["license"]["sha256"]
    if actual != expected:
        fail(
            "donor license hash mismatch: expected {}, got {}".format(expected, actual)
        )
    for notice in donor["notices"]:
        if not os.path.isfile(os.path.join(clone, notice)):
            fail("donor notice {} is missing at the pinned commit".format(notice))

    included = donor["included_paths"]
    excluded = [path.rstrip("/") for path in donor["excluded_paths"]]
    for path in included:
        if not os.path.exists(os.path.join(clone, path)):
            fail("included path {} is missing at the pinned commit".format(path))
        for ignored in excluded:
            if path == ignored or path.startswith(ignored + "/"):
                fail("included path {} is also excluded by {}".format(path, ignored))

    budget = donor["fixture_budget"]
    total = 0
    for path in budget["paths"]:
        if path not in included:
            fail("fixture {} is not an included path".format(path))
        fixture = os.path.join(clone, path)
        if not os.path.isfile(fixture):
            fail("fixture {} is missing at the pinned commit".format(path))
        total += os.path.getsize(fixture)
    if total > budget["max_bytes"]:
        fail(
            "fixture budget exceeded: {} bytes > {}".format(total, budget["max_bytes"])
        )
    return total


def write_destination(donor: dict, clone: str) -> None:
    destination = os.path.join(ROOT, donor["destination"])
    included = donor["included_paths"]
    if os.path.isdir(destination):
        for base, dirs, files in os.walk(destination):
            for name in dirs + files:
                path = os.path.join(base, name)
                if os.path.islink(path):
                    fail("destination has a symlink: {}".format(path))
            for name in files:
                rel = os.path.relpath(os.path.join(base, name), destination)
                if rel != MARKER and not any(
                    rel == path or rel.startswith(path + "/") for path in included
                ):
                    fail(
                        "destination has an unmanaged file {}/{}".format(
                            donor["destination"], rel
                        )
                    )
        shutil.rmtree(destination)
    os.makedirs(destination)
    for rel in included:
        source = os.path.join(clone, rel)
        target = os.path.join(destination, rel)
        if os.path.isdir(source):
            shutil.copytree(source, target)
        else:
            os.makedirs(os.path.dirname(target), exist_ok=True)
            shutil.copyfile(source, target)
            os.chmod(target, stat.S_IMODE(os.stat(source).st_mode))

    with open(os.path.join(destination, MARKER), "w", encoding="utf-8") as stream:
        stream.write("{} {}\n".format(donor["name"], donor["commit"]))

    with open(
        os.path.join(destination, donor["license"]["file"]), "rb"
    ) as stream:
        actual = hashlib.sha256(stream.read()).hexdigest()
    if actual != donor["license"]["sha256"]:
        fail("copied license does not match the recorded hash")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("donor", help="donor name as recorded in provenance.json")
    args = parser.parse_args()
    donor = load_donor(args.donor)
    clone = fetch(donor)
    fixture_bytes = verify_source(donor, clone)
    write_destination(donor, clone)
    print(
        "import-donor: {}@{} -> {} ({} paths, {} fixture bytes)".format(
            donor["name"],
            donor["commit"][:7],
            donor["destination"],
            len(donor["included_paths"]),
            fixture_bytes,
        )
    )


if __name__ == "__main__":
    main()
