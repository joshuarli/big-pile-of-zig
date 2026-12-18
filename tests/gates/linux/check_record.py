#!/usr/bin/env python3
import json
import os
import sys
from pathlib import Path
from typing import Any


def value_error(message: str) -> ValueError:
    return ValueError("check-record: " + message)


def require_object(value: Any, record: Path) -> dict[str, Any]:
    if not isinstance(value, dict):
        raise value_error("malformed JSON object in " + str(record))
    return value


def require_string(data: dict[str, Any], key: str, record: Path) -> str:
    value = data.get(key)
    if not isinstance(value, str) or not value:
        raise value_error("missing string field " + key + " in " + str(record))
    return value


def check_record(results_dir: Path, expected_revision: str) -> str:
    record = results_dir / "results.json"
    if not record.is_file():
        raise value_error("missing " + str(record))
    try:
        data = require_object(json.loads(record.read_text()), record)
    except json.JSONDecodeError as error:
        raise value_error("malformed JSON in " + str(record) + ": " + str(error)) from error

    revision = require_string(data, "revision", record)
    compiler = require_string(data, "compiler", record)
    counts = data.get("counts")
    if not isinstance(counts, dict):
        raise value_error("missing counts object in " + str(record))
    native = counts.get("native")
    emulated = counts.get("emulated")
    if isinstance(native, bool) or not isinstance(native, int) or isinstance(emulated, bool) or not isinstance(emulated, int):
        raise value_error("malformed execution counts in " + str(record))
    executed = native + emulated

    if revision != expected_revision:
        raise value_error("revision " + revision + " is not " + expected_revision)
    if compiler != "0.17.1":
        raise value_error("compiler " + compiler + " is not the pinned 0.17.1")
    if executed <= 0:
        raise value_error("no native or emulated profile executed")
    return "check-record: " + revision + " with compiler " + compiler + ", " + str(executed) + " executed profile(s)"


def main(argv: list[str]) -> int:
    if len(argv) not in (2, 3):
        print("usage: " + argv[0] + " RESULTS-DIR [EXPECTED-REVISION]", file=sys.stderr)
        return 2
    expected_revision = argv[2] if len(argv) == 3 else os.environ.get("EXPECTED_REVISION", "")
    if not expected_revision:
        print("usage: " + argv[0] + " RESULTS-DIR EXPECTED-REVISION", file=sys.stderr)
        print("or set EXPECTED_REVISION", file=sys.stderr)
        return 2
    try:
        message = check_record(Path(argv[1]), expected_revision)
    except ValueError as error:
        print(str(error), file=sys.stderr)
        return 1
    print(message)
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
