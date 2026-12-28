#!/usr/bin/env python3
"""Evidence-only labels: never manufacture or alter a verdict."""
import importlib.util
import json
from pathlib import Path
import sys
import tempfile

spec = importlib.util.spec_from_file_location("parity", Path(__file__).with_name("zxsh-parity.py"))
assert spec and spec.loader
parity = importlib.util.module_from_spec(spec)
sys.modules[spec.name] = parity
spec.loader.exec_module(parity)

suffix = parity.UNSUPPORTED_SUFFIX
diag = lambda label: f"err[zxsh.unsupported]: {label}{suffix}"
termination = parity.Termination("exit", 2)
checks = []

def check(name, actual, expected):
    checks.append((name, actual == expected))
    if actual != expected:
        print(f"{name}: expected {expected!r}, found {actual!r}", file=sys.stderr)

with tempfile.TemporaryDirectory(prefix="native-labels-") as temp:
    base = Path(temp)
    obs = parity.Observation(termination, b"", diag("a stream form").encode(), {})
    check("file-level", parity.native_unsupported_labels(base, obs, {},
          {"file::a": "unsupported", "file::b": "unsupported", "file::c": "passed"}),
          {"file::a": ["a stream form"], "file::b": ["a stream form"]})
    check("never annotate a difference", parity.native_unsupported_labels(base, obs, {}, {"file::a": "differ"}), {})
    root = base / "work/tmp/xsh-test-123-456-0-test"
    root.mkdir(parents=True)
    record = root / "zxsh-invocations.json"
    event = {"case_id": "file::a", "outcome": "failed", "detail": diag("an inferred type")}
    passed = {"case_id": "file::b", "outcome": "passed"}
    events = {"file::a": event, "file::b": passed}
    obs = parity.Observation(parity.Termination("exit", 1), b"", b"", {}, [], runner_pid=123)
    record.write_text(json.dumps([
        {"preparation_refused": True, "stderr_hex": diag("nested callable").encode().hex()},
        {"preparation_refused": True, "stderr_hex": diag("nested callable").encode().hex()},
        {"preparation_refused": False, "stderr_hex": diag("not a preparation refusal").encode().hex()},
        {"preparation_refused": True, "stderr_hex": "not-hex"},
    ]))
    verdicts = {"file::a": "unsupported", "file::b": "passed"}
    check("nested flags, event and dedup", parity.native_unsupported_labels(base, obs, events, verdicts),
          {"file::a": ["an inferred type", "nested callable"]})
    check("verdict map unchanged", verdicts, {"file::a": "unsupported", "file::b": "passed"})
    event["detail"] = "no diagnostic"
    record.write_text("malformed")
    check("missing nested classification explicit", parity.native_unsupported_labels(base, obs, events, verdicts),
          {"file::a": ["unclassified unsupported"]})
    check("runtime path normalization", parity.unsupported_diagnostic_labels(
          diag("in loaded module /tmp/private/module.xsh: this type")), {"in loaded module module.xsh: this type"})
    check("missing suffix not interpreted", parity.unsupported_diagnostic_labels("err[zxsh.unsupported]: truncated"), set())
    check("bounded label", parity.unsupported_diagnostic_labels(diag("a" * 257)), set())
    check("other diagnostic never labels", parity.unsupported_diagnostic_labels(
          "err[check.type-mismatch]: an inferred type" + suffix), set())
    check("multiple diagnostics same detail", parity.unsupported_diagnostic_labels(
          diag("a") + " " + diag("b")), {"a", "b"})
if len(sys.argv) == 3:
    reference, tool = (Path(arg).resolve() for arg in sys.argv[1:])
    with tempfile.TemporaryDirectory(prefix="native-labels-real-") as temp:
        base = Path(temp) / "nested"
        check("actual nested refusal and ordinary negative control",
              parity.preparation_output_control(reference, tool, base), True)
        base = Path(temp) / "direct"
        path = "tests/direct.xsh"
        files = {path: b"test refused { let _ = {a: map.empty()} }\n"}
        case = parity.Case("control/direct-refusal", f"xsh:{path}", [])
        events = base / "events.jsonl"
        obs = parity.observe_tool(tool, ["test", "--keep-temp", "--stop-on-unsupported",
                                  "--events-jsonl", str(events), path], case, files, base / "work",
                                  parity.DEFAULT_TIMEOUT, tools={"xsh": tool.with_name("zxsh")})
        verdicts, _, _ = parity.native_file_verdicts(reference, path, {path + "::refused": "passed"},
                                                      base, obs)
        check("actual direct refusal verdict", verdicts, {path + "::refused": "unsupported"})
        check("actual direct refusal label", parity.native_unsupported_labels(
              base, obs, parity.finished_cases(events), verdicts), {path + "::refused": ["`map.empty`"]})
elif len(sys.argv) != 1:
    raise SystemExit("usage: test-native-unsupported-labels.py [REFERENCE ZXSHT]")
print(f"{sum(ok for _, ok in checks)}/{len(checks)} evidence-only observation controls")
raise SystemExit(any(not ok for _, ok in checks))
