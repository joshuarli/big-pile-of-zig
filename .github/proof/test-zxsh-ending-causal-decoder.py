"""Offline receipt checks. No original XSH ending is executed.

Pass the unmodified prior driver and authenticated archived v1 artifact:
  python3 -I -B test-zxsh-ending-causal-decoder.py LEGACY_DRIVER V1_ZIP
The synthetic v2 traces are decoder controls, never runtime evidence.
"""
import hashlib
import json
from pathlib import Path
import runpy
import sys
import zipfile

LEGACY_BLOB = "9ae11ba9c26f5450ea429bba01b735363915d364"
V1_ZIP = "22545d8e93e6bb287c970530710cbd6059f8d09e2fd3a334db829116a96b2b45"
V1_EVENTS = "ea720f31383216dc07daa6b74472e55fbc6daeccc6504986fde73aaa429d1ad5"
V1_SUMMARY = "722d26b24e39f79e6a3144bfc818117df2eeac8bb21fde79f8579677ff0f57dc"
ORIGINAL_SHA = "ac0e8f4b009e1cbab8c1738479cace69a7ba1b924bb59ecbb8ffefc398f35b37"
BASE = [
    (1000, "begin", (0, 0, 0)),
    (1001, "clock_domain", (900, 901, 902)),
    (2002, "within_open", (300_002_000, 300, 13)),
]
HANDLER = (100_000_000, "primary_handler", (15, 0, 0))
WAIT_NS = 300_002_001
EMPTY = (WAIT_NS, "wait_empty", (15, 15, 1))
FINAL = (WAIT_NS + 100, "runtime_status", (3, 0, 0))


def blob(data):
    return hashlib.sha1(f"blob {len(data)}\0".encode() + data).hexdigest()


def sha(data):
    return hashlib.sha256(data).hexdigest()


def trace(rows, schema=2, primary=15, escalation=0, invalid=(0, 0, 0, 0)):
    events = [f"{i}\t{ns}\t{kind}\t{a}\t{b}\t{c}"
              for i, (ns, kind, (a, b, c)) in enumerate(rows)]
    flags = "\t".join(map(str, invalid))
    footer = f"end\t{len(events)}\t{flags}\t{primary}\t{escalation}"
    return "\n".join(["zxsh-ending-timing-ready-v1",
                      f"zxsh-ending-timing v{schema} CLOCK_MONOTONIC",
                      *events, footer, ""])


def detail(cause=2, observed=False, suppressed=False, suppression=0, pidfd=0, wake=1, ns=WAIT_NS):
    return (ns, "wait_empty_detail",
            (cause | (int(observed) << 8) | (int(suppressed) << 9), suppression, pidfd | (wake << 16)))


def main():
    assert len(sys.argv) == 3, __doc__
    legacy_path, archive_path = map(Path, sys.argv[1:])
    assert blob(legacy_path.read_bytes()) == LEGACY_BLOB
    assert sha(archive_path.read_bytes()) == V1_ZIP
    old = runpy.run_path(str(legacy_path))["parse_trace"]
    new = runpy.run_path(str(Path(__file__).with_name("zxsh-ending-causal.py")))["parse_trace"]

    rejected = []
    accepted = []

    def reject(name, raw, *, schema=2, status=3, control=False, validator=new):
        try:
            validator(raw, status, control=control, **({} if validator is old else {"schema": schema}))
        except ValueError as error:
            rejected.append({"name": name, "error": str(error)})
        else:
            raise AssertionError(f"accepted negative control: {name}")

    def positive(name, raw, *, schema=2, status=3, control=False):
        result = new(raw, status, control=control, schema=schema)
        accepted.append({"name": name, "result": result})
        return result

    # Archived v1 artifact preserved verbatim. Exact original raw hashes and
    # all 24 real armed rows + actual FD-admission control must retain their old
    # interpretations; no synthetic mutations are attributed to this archive.
    with zipfile.ZipFile(archive_path) as archive:
        assert archive.testzip() is None
        assert sha(archive.read("events.jsonl")) == V1_EVENTS
        assert sha(archive.read("summary.json")) == V1_SUMMARY
        assert sha(archive.read("original.xsh")) == ORIGINAL_SHA
        rows = [json.loads(line) for line in archive.read("events.jsonl").splitlines()]
        assert len(rows) == 120
        armed = [row for row in rows if row["arm"] == "diagnostic-armed"]
        assert sorted(row["ordinal"] for row in armed) == list(range(24))
        for row in armed:
            assert old(row["trace"], row["status"]) == new(row["trace"], row["status"], schema=1) == row["trace_validation"]
            assert new(row["trace"], row["status"]) == row["trace_validation"], "legacy default changed"
            reject(f"archive-v1-{row['ordinal']}-as-v2", row["trace"], status=row["status"])
        control = json.loads(archive.read("fd-control.json"))
        assert control["status"] == 0 and control["stdout"].split() == ["diagnostic-fd-closed"]
        assert old(control["trace"], 0, control=True) == new(control["trace"], 0, control=True, schema=1) == json.loads(archive.read("fd-control-validation.json"))
        reject("archive-v1-control-as-v2", control["trace"], status=0, control=True)

    # Synthetic positive cases, separate from the preserved archive.
    simple = BASE + [HANDLER, EMPTY, detail(), FINAL]
    a = positive("v2-wake-only", trace(simple))
    assert a["wait_empty_detail"][0]["cause"] == "wake"
    assert a["wait_empty_detail"][0]["wake_readable"]
    assert a["clock_domain"]["args"] == [900, 901, 902]
    assert a["within_open"]["args"][0] == 300_002_000
    assert a["runtime_status"]["args"][0] == 3
    assert a["wait_empty_detail"][0]["wait_empty_index"] == a["wait_empty"][0]["index"]
    assert a["wait_empty_detail"][0]["ns"] == a["wait_empty"][0]["ns"]
    both = detail(observed=True, suppressed=True, suppression=1, pidfd=1, wake=1)
    a = positive("v2-both-ready-cached-term", trace(BASE + [HANDLER, EMPTY, both, FINAL]))
    assert a["wait_empty_detail"][0]["terminal_suppressed"] and a["wait_empty_detail"][0]["pidfd_revents"] == 1
    a = positive("v2-deadline-with-suppressed-term", trace(BASE + [HANDLER, EMPTY, detail(3, True, True, 1, wake=0), FINAL]))
    assert a["wait_empty_detail"][0]["cause"] == "deadline" and a["wait_empty_detail"][0]["terminal_suppressed"]
    a = positive("v2-deadline-no-term", trace(BASE + [HANDLER, EMPTY, detail(3, wake=0), FINAL]))
    assert not a["wait_empty_detail"][0]["terminal_observed"]
    a = positive("v2-handler-between-pair", trace(BASE + [EMPTY, (WAIT_NS + 1, "primary_handler", (15, 0, 0)), both, FINAL]))
    assert a["wait_empty_detail"][0]["wait_empty_index"] + 2 == a["wait_empty_detail"][0]["index"]
    a = positive("v2-kernel-exceptional-wake-retained", trace(BASE + [HANDLER, EMPTY, detail(wake=0x20), FINAL]))
    assert a["wait_empty_detail"][0]["exceptional_revents"] and not a["wait_empty_detail"][0]["wake_readable"]
    a = positive("v2-two-pairs", trace(BASE + [HANDLER, EMPTY, detail(), EMPTY, both, FINAL]))
    assert len(a["wait_empty_detail"]) == 2
    assert len({d["wait_empty_index"] for d in a["wait_empty_detail"]}) == 2
    assert positive("v2-no-empty-no-detail", trace(BASE + [HANDLER, FINAL]))["wait_empty_detail"] == []
    assert positive("v2-control-no-empty", trace(BASE[:2] + [(2000, "runtime_status", (0, 0, 0))], primary=0), status=0, control=True)["classification"] == "fd-admission-control"
    legacy_raw = trace(BASE + [HANDLER, EMPTY, FINAL], schema=1)
    assert positive("v1-legacy-empty-without-v2-detail", legacy_raw, schema=1) == old(legacy_raw, 3)

    # New pair/field rejection controls.
    failing_details = [
        ("empty-cause-none", (0, 0, 0)),
        ("empty-cause-term", (1, 0, 0)),
        ("unknown-cause", (4, 0, 0)),
        ("reserved-flag", (2 | 0x400, 0, 1 << 16)),
        ("observed-without-suppression", (2 | 0x100, 0, 1 << 16)),
        ("suppressed-without-observed", (2 | 0x200, 1, 1 << 16)),
        ("suppressed-zero-revents", (2 | 0x300, 0, 1 << 16)),
        ("suppression-without-flags", (2, 1, 1 << 16)),
        ("suppression-unrequested-bit", (2 | 0x300, 0x4, 1 << 16)),
        ("suppression-over-u16", (2 | 0x300, 1 << 16, 1 << 16)),
        ("poll-over-u32", (2, 0, 1 << 32)),
        ("pidfd-unrequested-bit", (2, 0, 0x4 | (1 << 16))),
        ("wake-unrequested-bit", (2, 0, 0x4 << 16)),
        ("wake-without-revents", (2, 0, 1)),
        ("deadline-with-wake-revents", (3, 0, 1 << 16)),
        ("deadline-with-pidfd-revents", (3, 0, 1)),
        ("negative-detail", (-1, 0, 1 << 16)),
        ("over-u64-detail", (1 << 64, 0, 1 << 16)),
    ]
    for name, args in failing_details:
        reject(name, trace(BASE + [HANDLER, EMPTY, (WAIT_NS, "wait_empty_detail", args), FINAL]))
    reject("missing-detail", trace(BASE + [HANDLER, EMPTY, FINAL]))
    reject("orphan-detail", trace(BASE + [HANDLER, detail(), FINAL]))
    reject("duplicate-detail", trace(BASE + [HANDLER, EMPTY, detail(), detail(), FINAL]))
    reject("two-empties-one-detail", trace(BASE + [HANDLER, EMPTY, EMPTY, detail(), FINAL]))
    reject("different-timestamp", trace(BASE + [HANDLER, EMPTY, detail(ns=WAIT_NS+1), FINAL]))
    reject("synchronous-interleave", trace(BASE + [HANDLER, EMPTY, (WAIT_NS, "relay_checkpoint", (15, 15, 1)), detail(), FINAL]))
    for name, args in [("primary-over-u8", (256, 15, 1)), ("relay-over-u8", (15, 256, 1)), ("invalid-scope", (15, 15, 2))]:
        reject(name, trace(BASE + [HANDLER, (WAIT_NS, "wait_empty", args), detail(), FINAL]))
    reject("negative-timestamp", trace(BASE + [HANDLER, (-1, "wait_empty", (15, 15, 1)), detail(ns=-1), FINAL]))

    # Existing v1 semantics and cross-version admission remain explicit.
    good = trace(simple)
    reject("v2-as-v1", good, schema=1)
    reject("v2-to-exact-old-decoder", good, validator=old)
    reject("new-event-in-v1-header", trace(simple, schema=1), schema=1)
    reject("v1-as-v2", legacy_raw)
    reject("unknown-schema", good, schema=3)
    reject("boolean-schema", good, schema=True)
    reject("unknown-event", trace(BASE + [HANDLER, (WAIT_NS, "not_real", (0, 0, 0)), FINAL]))
    reject("marker-changed", good.replace("ready-v1", "ready-v2", 1))
    reject("clock-header-changed", good.replace("CLOCK_MONOTONIC", "CLOCK_REALTIME", 1))
    reject("non-ascii-row", good.replace("wait_empty_detail", "wait_empty_détail", 1))
    reject("crlf-wire", good.replace("\n", "\r\n"))
    reject("vertical-tab-wire", good.replace("\n", "\v", 1))
    reject("noncanonical-index", good.replace("\n1\t1001", "\n01\t1001", 1))
    reject("noncanonical-argument", good.replace("\t15\t15\t1\n", "\t+15\t15\t1\n", 1))
    reject("noncanonical-footer", good.replace("end\t", "end\t0", 1))
    reject("truncated-footer-newline", good.rstrip("\n"))
    reject("nonsequential-index", good.replace("\n1\t1001", "\n2\t1001", 1))
    reject("clock-order", good.replace("900\t901\t902", "902\t901\t900", 1))
    reject("changed-within-limit", good.replace("300002000\t300\t13", "300002000\t301\t13", 1))
    reject("mismatched-terminal-status", good, status=0)
    reject("missing-handler-inventory", trace(BASE + [EMPTY, detail(), FINAL]))
    reject("incorrect-handler-number", trace(simple, primary=2))
    reject("out-of-range-footer-signal", trace(simple, primary=256))
    for index, name in enumerate(("overflow", "incomplete", "invalid-clock", "invalid-signal")):
        flags = tuple(int(i == index) for i in range(4))
        reject("sealed-" + name, trace(simple, invalid=flags))
    reject("wrong-denominator", good.replace(f"end\t{len(simple)}\t", f"end\t{len(simple)+1}\t", 1))

    print(json.dumps({
        "scope": "decoder-only synthetic controls and unchanged authenticated v1 artifact; no runtime execution",
        "legacy_blob": LEGACY_BLOB, "v1_archive_sha256": V1_ZIP,
        "archived_v1_exact_armed": len(armed), "archived_v1_exact_fd_control": 1,
        "synthetic_accepted": accepted, "rejected": rejected,
        "synthetic_accepted_count": len(accepted), "rejected_count_including_archive_schema_controls": len(rejected),
    }, sort_keys=True, indent=2))


if __name__ == "__main__":
    main()
