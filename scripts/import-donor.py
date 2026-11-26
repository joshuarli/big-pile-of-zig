#!/usr/bin/env python3
"""Fetch a pinned donor snapshot and copy only its recorded paths.

Usage: python3 ./scripts/import-donor.py <donor name in provenance.json>

Example: python3 ./scripts/import-donor.py deatil/zig-sm3

Ctrl-C or SIGTERM cancels the git child, discards the staged tree, and ends as
signal death (shell status 128 + signal). The git fetch is bounded to 300 s.
"""

import argparse
import hashlib
import json
import os
import re
import shutil
import signal
import stat
import subprocess
import sys
import tempfile
import uuid
from typing import NoReturn

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PROVENANCE = os.path.join(ROOT, "provenance.json")
IMPORTS = os.path.join(ROOT, ".work", "imports")
MARKER = ".donor"
FETCH_TIMEOUT_SECONDS = 300
TERMINATE_GRACE_SECONDS = 10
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


class ImportInterrupted(Exception):
    def __init__(self, signum: int):
        super().__init__(signum)
        self.signum = signum


def raise_interrupted(signum: int, _frame: object) -> None:
    raise ImportInterrupted(signum)


def fail(message: str) -> NoReturn:
    print("import-donor: " + message, file=sys.stderr)
    raise SystemExit(1)


def signal_child_group(child: subprocess.Popen[str], signum: int) -> None:
    try:
        os.killpg(child.pid, signum)
    except ProcessLookupError:
        pass


def reap_child_group(child: subprocess.Popen[str], signum: int) -> None:
    signal_child_group(child, signum)
    try:
        child.communicate(timeout=TERMINATE_GRACE_SECONDS)
    except subprocess.TimeoutExpired:
        signal_child_group(child, signal.SIGKILL)
        child.communicate()


def git(
    args: list[str],
    cwd: str | None = None,
    check: bool = True,
    timeout: int | None = None,
) -> str | None:
    command = ["git", *args]
    try:
        child = subprocess.Popen(
            command,
            cwd=cwd,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            start_new_session=True,
        )
    except OSError as error:
        fail("cannot start git {}: {}".format(args[0], error))
    with child:
        try:
            stdout, stderr = child.communicate(timeout=timeout)
        except subprocess.TimeoutExpired:
            reap_child_group(child, signal.SIGTERM)
            fail("git {} timed out after {}s".format(args[0], timeout))
        except ImportInterrupted as interruption:
            reap_child_group(child, interruption.signum)
            raise
    if child.returncode != 0:
        if check:
            detail = stderr.strip() or stdout.strip()
            fail("git {} failed: {}".format(args[0], detail))
        return None
    return stdout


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
    if os.path.islink(clone):
        fail("clone path is a symlink: {}".format(clone))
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
        git(
            ["-C", clone, "fetch", "--depth", "1", "origin", commit],
            timeout=FETCH_TIMEOUT_SECONDS,
        )
    git(["-C", clone, "reset", "--hard", "--quiet", commit])
    git(["-C", clone, "clean", "-fdq"])
    head = git(["-C", clone, "rev-parse", "HEAD"])
    if head is None or head.strip() != commit:
        fail("clone is not at the pinned commit {}".format(commit))
    return clone


def reject_source_symlinks(donor: dict, clone: str) -> None:
    paths = [donor["license"]["file"], *donor["notices"], *donor["included_paths"]]
    for rel in paths:
        source = os.path.join(clone, rel)
        if os.path.islink(source):
            fail("donor path is a symlink: {}".format(rel))
        if not os.path.isdir(source):
            continue
        for base, dirs, files in os.walk(source):
            for name in dirs + files:
                path = os.path.join(base, name)
                if os.path.islink(path):
                    fail(
                        "donor path is a symlink: {}".format(
                            os.path.relpath(path, clone)
                        )
                    )


def verify_source(donor: dict, clone: str) -> int:
    reject_source_symlinks(donor, clone)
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


def check_managed_destination(donor: dict, destination: str) -> None:
    included = donor["included_paths"]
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


def build_destination(donor: dict, clone: str, stage: str) -> None:
    for rel in donor["included_paths"]:
        source = os.path.join(clone, rel)
        target = os.path.join(stage, rel)
        if os.path.isdir(source):
            shutil.copytree(source, target)
        else:
            os.makedirs(os.path.dirname(target), exist_ok=True)
            shutil.copyfile(source, target)
            os.chmod(target, stat.S_IMODE(os.stat(source).st_mode))
    with open(os.path.join(stage, MARKER), "w", encoding="utf-8") as stream:
        stream.write("{} {}\n".format(donor["name"], donor["commit"]))


def validate_destination(donor: dict, stage: str) -> None:
    expected = "{} {}\n".format(donor["name"], donor["commit"])
    with open(os.path.join(stage, MARKER), encoding="utf-8") as stream:
        if stream.read() != expected:
            fail("staged donor marker does not match provenance")
    with open(os.path.join(stage, donor["license"]["file"]), "rb") as stream:
        actual = hashlib.sha256(stream.read()).hexdigest()
    if actual != donor["license"]["sha256"]:
        fail("staged license does not match the recorded hash")
    for rel in donor["included_paths"]:
        if not os.path.lexists(os.path.join(stage, rel)):
            fail("staged path is missing: {}".format(rel))


def cleanup_tree(path: str) -> None:
    try:
        shutil.rmtree(path)
    except OSError as error:
        print(
            "import-donor: could not remove {}: {}".format(path, error),
            file=sys.stderr,
        )


def write_destination(donor: dict, clone: str) -> None:
    destination = os.path.join(ROOT, donor["destination"])
    parent = os.path.dirname(destination)
    name = os.path.basename(destination)
    if os.path.islink(destination):
        fail("destination is a symlink: {}".format(donor["destination"]))
    if os.path.isdir(destination):
        check_managed_destination(donor, destination)
    os.makedirs(parent, exist_ok=True)
    stage = tempfile.mkdtemp(prefix="." + name + ".tmp-", dir=parent)
    backup: str | None = None
    try:
        try:
            build_destination(donor, clone, stage)
            validate_destination(donor, stage)
            if os.path.lexists(destination):
                backup = os.path.join(
                    parent, ".{}.backup-{}".format(name, uuid.uuid4().hex)
                )
                os.replace(destination, backup)
            os.replace(stage, destination)
        except BaseException:
            if (
                backup is not None
                and os.path.lexists(backup)
                and not os.path.lexists(destination)
            ):
                try:
                    os.replace(backup, destination)
                except OSError as error:
                    print(
                        "import-donor: could not restore {} to {}: {}".format(
                            backup, destination, error
                        ),
                        file=sys.stderr,
                    )
            raise
    finally:
        if os.path.lexists(stage):
            cleanup_tree(stage)
        if backup is not None and os.path.lexists(destination) and os.path.lexists(backup):
            cleanup_tree(backup)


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


def cli() -> None:
    signums = (signal.SIGINT, signal.SIGTERM)
    previous = {signum: signal.getsignal(signum) for signum in signums}
    for signum in signums:
        signal.signal(signum, raise_interrupted)
    try:
        try:
            main()
        except ImportInterrupted as interruption:
            name = signal.Signals(interruption.signum).name
            print("import-donor: interrupted by {}".format(name), file=sys.stderr)
            signal.signal(interruption.signum, signal.SIG_DFL)
            os.kill(os.getpid(), interruption.signum)
            raise SystemExit(128 + interruption.signum)
        except json.JSONDecodeError as error:
            fail("invalid {}: {}".format(os.path.relpath(PROVENANCE, ROOT), error))
        except (OSError, subprocess.SubprocessError) as error:
            fail("filesystem or subprocess failure: {}".format(error))
    finally:
        for signum, handler in previous.items():
            if signal.getsignal(signum) is raise_interrupted:
                signal.signal(signum, handler)


if __name__ == "__main__":
    cli()
