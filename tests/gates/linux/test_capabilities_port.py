#!/usr/bin/env python3
"""Compare capability observations, without pretending a supplied libc is detected."""
import argparse
import json
import os
from pathlib import Path
import platform
import subprocess
import sys

def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("reference", type=Path)
    parser.add_argument("--zxsh", type=Path)
    parser.add_argument("--receipt", type=Path)
    args = parser.parse_args()
    helper = Path(__file__).resolve().with_name("capabilities.xsh")
    legacy = Path(__file__).resolve().with_name("capabilities.py")
    arms = [("reference", args.reference.resolve())]
    if args.zxsh:
        arms.append(("zxsh", args.zxsh.resolve()))
    legacy_result = json.loads(subprocess.check_output([sys.executable, str(legacy)], text=True))
    libc_name, libc_version = platform.libc_ver()
    libc_name = libc_name or "musl"
    receipt = []
    for arm, executable in arms:
        for identity in ((libc_name, libc_version), ("musl", "")):
            before = os.statvfs(".")
            result = subprocess.run([str(executable), str(helper), *identity], capture_output=True, text=True)
            after = os.statvfs(".")
            value = json.loads(result.stdout) if result.returncode == 0 else None
            expected = dict(legacy_result, libc=identity[0], libc_version=identity[1])
            expected.pop("filesystem_available_blocks")
            good = (
                result.returncode == 0 and not result.stderr and value is not None
                and {k: v for k, v in value.items() if k != "filesystem_available_blocks"} == expected
                and min(before.f_bavail, after.f_bavail) <= value["filesystem_available_blocks"]
                <= max(before.f_bavail, after.f_bavail)
            )
            receipt.append(dict(arm=arm, case="observed-host" if identity == (libc_name, libc_version)
                                else "explicit-label-only", libc=identity, result=value,
                                available_before=before.f_bavail, available_after=after.f_bavail,
                                rc=result.returncode, stderr=result.stderr, passed=good))
        for invalid in ([], ["musl"], ["unknown", ""], ["musl", "", "extra"]):
            result = subprocess.run([str(executable), str(helper), *invalid], capture_output=True, text=True)
            receipt.append(dict(arm=arm, case="usage-refusal", arguments=invalid, rc=result.returncode,
                                stdout=result.stdout, stderr=result.stderr, passed=result.returncode == 2
                                and not result.stdout and result.stderr.startswith("usage: ")))
    if args.receipt:
        args.receipt.write_text(json.dumps(dict(legacy=legacy_result, rows=receipt), indent=2) + "\n")
    failures = [row for row in receipt if not row["passed"]]
    for row in failures:
        print(json.dumps(row), file=sys.stderr)
    print(f"{len(receipt) - len(failures)}/{len(receipt)} controls")
    return int(bool(failures))

if __name__ == "__main__":
    raise SystemExit(main())
