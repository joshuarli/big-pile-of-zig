#!/usr/bin/env python3
"""Prove the differential lane catches a decoder that disagrees with references.

Runs the clean campaign first (it must agree), then repeats it with a planted
decoder defect in the harness for two codecs. Each defective campaign must
exit nonzero, name the planted codec, and report a minimized input that
reproduces the disagreement.
"""

import argparse
import json
import subprocess
import sys
from pathlib import Path

DRIVER = Path(__file__).resolve().parent / "differential.py"
REPORTS = Path(".work/tmp/fuzz")


def campaign(args: argparse.Namespace, planted: str | None, name: str) -> tuple[int, dict[str, object], str]:
    report = REPORTS / ("planted-" + name + ".json")
    command = [
        sys.executable,
        str(DRIVER),
        "--harness",
        args.harness,
        "--rounds",
        str(args.rounds),
        "--seed",
        args.seed,
        "--report",
        str(report),
        "--min-budget",
        "40",
        "--max-reports",
        "1",
    ]
    if planted:
        command.append("--plant-defect=" + planted)
    process = subprocess.run(command, stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=600)
    output = process.stdout.decode("utf-8", "replace") + process.stderr.decode("utf-8", "replace")
    return process.returncode, json.loads(report.read_text(encoding="utf-8")), output


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("harness")
    parser.add_argument("--rounds", type=int, default=12)
    parser.add_argument("--seed", default="0x4242505a")
    args = parser.parse_args()
    REPORTS.mkdir(parents=True, exist_ok=True)

    code, report, output = campaign(args, None, "clean")
    if code != 0 or report["total_disagreements"] != 0:
        print(output, file=sys.stderr)
        print("planted-defect: clean campaign unexpectedly disagreed", file=sys.stderr)
        return 1
    print("planted-defect: clean campaign agreed on {} comparisons".format(report["total_comparisons"]))

    for codec in ("zstd", "gzip"):
        code, report, output = campaign(args, codec, codec)
        if code == 0:
            print(output, file=sys.stderr)
            print("planted-defect: {} defect was not detected".format(codec), file=sys.stderr)
            return 1
        entries = [entry for entry in report["disagreements"] if entry["codec"] == codec]
        if not entries:
            print("planted-defect: no {} disagreement was reported".format(codec), file=sys.stderr)
            return 1
        if not all(entry["reproduces"] for entry in entries):
            print("planted-defect: minimized {} input does not reproduce".format(codec), file=sys.stderr)
            return 1
        sizes = [len(bytes.fromhex(entry["minimized_hex"])) for entry in entries]
        print(
            "planted-defect: {} defect detected in {} comparisons, minimized to {} byte(s)".format(
                codec, report["total_comparisons"], min(sizes)
            )
        )
    print("planted-defect: detection proof passed")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
