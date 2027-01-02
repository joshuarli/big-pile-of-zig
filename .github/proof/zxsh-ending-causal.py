"""One causal probe using unmodified model source, no release waiver."""
import concurrent.futures
import hashlib
import json
import os
from pathlib import Path
import signal
import sys
import tempfile
import time

ORIGINAL = '''error E = Bad(m: Str)
defer {
  print "g"
  exit 0
}
errdefer { print "ge" }
let w1: Result[Unit] = within 300ms {
  time.sleep(200ms)?
  print "s2"
  run sh -c r"kill -TERM $PPID; sleep 0.3; echo r3"
  print "never"
}
print "never"
'''
ORIGINAL_SHA = "ac0e8f4b009e1cbab8c1738479cace69a7ba1b924bb59ecbb8ffefc398f35b37"

CONTROL = 'run sh -c r"test ! -e /proc/self/fd/191 && echo diagnostic-fd-closed"\n'
MAGIC = b"zxsh-ending-timing-ready-v1\n"
ARMS = ("acf", "f95", "rust", "diagnostic-armed", "diagnostic-unarmed")
EXPECTED = ["s2", "ge", "g"]
PER_ARM = 24
LIMIT_S = 20
FD = 191
SHELL_SIGNAL_DEFAULTS = [signal.SIGHUP, signal.SIGINT, signal.SIGTERM, signal.SIGPIPE, signal.SIGXFSZ]


def now():
    return time.clock_gettime_ns(time.CLOCK_MONOTONIC)


def sha(data):
    return hashlib.sha256(data).hexdigest()


def wait_status(pid, deadline):
    while now() < deadline:
        got, status = os.waitpid(pid, os.WNOHANG)
        if got:
            return os.waitstatus_to_exitcode(status)
        time.sleep(0.002)
    try:
        os.killpg(pid, signal.SIGKILL)
    except ProcessLookupError:
        pass
    os.waitpid(pid, 0)
    return None


def run(tool, path, armed):
    # Exactly the ending gate's own child/session/redirects/environment.
    # Only the separately identified diagnostic arm receives an owner-created
    # private regular file on descriptor 191. Other file descriptors use
    # O_CLOEXEC and cannot leak through concurrent posix_spawn calls.
    command = 'cd "$1" && exec "$2" script.xsh </dev/null >out 2>err'
    descriptor = None
    actions = []
    if armed:
        descriptor = os.open(path / "timing.tsv", os.O_CREAT | os.O_EXCL | os.O_RDWR | os.O_CLOEXEC, 0o600)
        if descriptor == FD:
            duplicate = os.dup(descriptor)
            os.close(descriptor)
            descriptor = duplicate
        assert descriptor != FD
        assert os.write(descriptor, MAGIC) == len(MAGIC)
        actions = [(os.POSIX_SPAWN_DUP2, descriptor, FD), (os.POSIX_SPAWN_CLOSE, descriptor)]
    launch = now()
    try:
        pid = os.posix_spawn(
            "/bin/sh", ["sh", "-c", command, "sh", str(path), str(tool)],
            {"PATH": "/usr/bin:/bin", "HOME": str(path)}, setsid=True,
            setsigdef=SHELL_SIGNAL_DEFAULTS, file_actions=actions,
        )
    finally:
        if descriptor is not None:
            os.close(descriptor)
    status = wait_status(pid, launch + LIMIT_S * 1_000_000_000)
    done = now()
    return {
        "pid": pid, "launch_monotonic_ns": launch, "exit_observed_monotonic_ns": done,
        "status": status, "stdout": (path / "out").read_text(errors="replace"),
        "stderr": (path / "err").read_text(errors="replace"),
        "trace": (path / "timing.tsv").read_text(errors="replace") if armed else None,
    }


# Exact event registry from the isolated recorder, before and after the
# diagnostic-only wait observation. Never infer a schema from received bytes.
V1_EVENTS = frozenset("""
    begin clock_domain within_open primary_handler escalation_handler
    command_spawn_begin command_spawn_end command_wait_begin wait_wake_selected
    relay_checkpoint relay_forward wait_term wait_empty command_expire_begin
    command_expire_end command_canceled within_expired within_unwind timeout_result
    begin_unwind stop_body answer_begin answer_after_deadline_check
    answer_committed fail_for_shutdown outcome_decided picked_status runtime_status
""".split())
# Linux x86-64 POLLIN plus the three kernel-returned unrequested conditions.
# Neither OUT nor an arbitrary u16 bit is a legal result of these POLLIN polls.
POLL_IN = 0x01
POLL_EXCEPTIONAL = 0x08 | 0x10 | 0x20  # ERR, HUP, NVAL
POLL_READ_RESULTS = POLL_IN | POLL_EXCEPTIONAL
ASYNC_HANDLER = {"primary_handler", "escalation_handler"}
U64_MAX = (1 << 64) - 1


def wait_details(rows):
    details = []
    pending = None
    for row in rows:
        kind = row["event"]
        if kind == "wait_empty":
            if pending is not None:
                raise ValueError("previous wait_empty lacks its v2 detail")
            primary, relay, scope_first = row["args"]
            if not 0 <= primary <= 255 or not 0 <= relay <= 255 or scope_first not in (0, 1):
                raise ValueError("invalid wait_empty signal/scope")
            pending = row
        elif kind == "wait_empty_detail":
            if pending is None or row["ns"] != pending["ns"]:
                raise ValueError("orphan or different-timestamp wait_empty_detail")
            bits, suppression, poll = row["args"]
            cause = bits & 0xff
            terminal_observed = bool(bits & 0x100)
            terminal_suppressed = bool(bits & 0x200)
            if bits & ~0x3ff or cause not in (2, 3):
                raise ValueError("invalid final empty wait cause/flags")
            # An observed term would have ended waitChecking unless it was
            # suppressed. Both flags are sticky across the same waitChecking.
            if terminal_observed != terminal_suppressed or bool(suppression) != terminal_suppressed:
                raise ValueError("inconsistent terminal observation/suppression")
            if suppression & ~POLL_READ_RESULTS or poll > 0xffffffff:
                raise ValueError("invalid suppression/poll result width or bits")
            pidfd_revents, wake_revents = poll & 0xffff, (poll >> 16) & 0xffff
            if (pidfd_revents | wake_revents) & ~POLL_READ_RESULTS:
                raise ValueError("invalid POLLIN poll result bits")
            if (cause == 2 and wake_revents == 0) or (cause == 3 and poll != 0):
                raise ValueError("inconsistent final empty wait cause/revents")
            details.append({
                **row,
                "wait_empty_index": pending["index"],
                "primary": pending["args"][0],
                "relay": pending["args"][1],
                "scope_first": bool(pending["args"][2]),
                "cause": "wake" if cause == 2 else "deadline",
                "terminal_observed": terminal_observed,
                "terminal_suppressed": terminal_suppressed,
                "suppression_revents": suppression,
                "pidfd_revents": pidfd_revents,
                "wake_revents": wake_revents,
                # HUP/ERR/NVAL are real outcomes, not evidence that the signal
                # wake byte was readable. Preserve them without upgrading cause.
                "wake_readable": bool(wake_revents & POLL_IN),
                "exceptional_revents": bool((suppression | pidfd_revents | wake_revents) & POLL_EXCEPTIONAL),
            })
            pending = None
        elif pending is not None and kind not in ASYNC_HANDLER:
            # Handler reservations may interleave the pair; no synchronous
            # evaluation event may. Pair by reservation order and same clock.
            raise ValueError("wait_empty detail interrupted by a synchronous event")
    if pending is not None:
        raise ValueError("unpaired final wait_empty")
    return details


def parse_trace(raw, status, control=False, *, schema=1):
    # Legacy quiet-host bundle still pins v1 products/decoder. A new bundle
    # must explicitly pin its v2 producer+decoder and pass schema=2; neither
    # parser mode accepts the other header.
    if type(schema) is not int or schema not in (1, 2) or not isinstance(raw, str):
        raise ValueError("invalid requested trace schema or trace value")
    if schema == 2:
        if not raw.isascii() or "\r" in raw or not raw.endswith("\n"):
            raise ValueError("v2 trace requires exact ASCII LF records")
        lines = raw[:-1].split("\n")
    else:
        lines = raw.splitlines()
    if len(lines) < 4 or lines[0] != MAGIC.decode().strip() or lines[1] != f"zxsh-ending-timing v{schema} CLOCK_MONOTONIC":
        raise ValueError("missing admitted trace header")
    if not raw.endswith("\n"):
        raise ValueError("unterminated trace")
    footer = lines[-1].split("\t")
    if len(footer) != 8 or footer[0] != "end":
        raise ValueError("missing exact trace footer")
    if schema == 2 and any(not value.isascii() or not value.isdigit() or (len(value) > 1 and value[0] == "0") for value in footer[1:]):
        raise ValueError("noncanonical v2 footer integer")
    count, overflow, incomplete, clock_invalid, signal_invalid, primary, escalation = map(int, footer[1:])
    if not 0 < count <= 256 or any((overflow, incomplete, clock_invalid, signal_invalid)):
        raise ValueError(f"unsealed/incomplete trace: {footer}")
    if schema == 2 and (not 0 <= primary <= 255 or not 0 <= escalation <= 255):
        raise ValueError("invalid sealed signal range")
    allowed = V1_EVENTS if schema == 1 else V1_EVENTS | {"wait_empty_detail"}
    rows = []
    for i, line in enumerate(lines[2:-1]):
        fields = line.split("\t")
        if len(fields) != 6 or int(fields[0]) != i:
            raise ValueError("nonsequential trace index")
        if schema == 2 and any(not value.isascii() or not value.isdigit() or (len(value) > 1 and value[0] == "0") for value in fields[:2] + fields[3:]):
            raise ValueError("noncanonical v2 row integer")
        ns = int(fields[1])
        if ns <= 0:
            raise ValueError("invalid timestamp")
        if fields[2] not in allowed:
            raise ValueError("unknown event for requested trace schema")
        args = list(map(int, fields[3:]))
        if schema == 2 and (ns > U64_MAX or any(not 0 <= value <= U64_MAX for value in args)):
            raise ValueError("event timestamp or argument outside u64")
        rows.append({"index": i, "ns": ns, "event": fields[2], "args": args})
    if len(rows) != count:
        raise ValueError("reservation denominator mismatch")
    def one(kind):
        values = [e for e in rows if e["event"] == kind]
        if len(values) != 1:
            raise ValueError(f"expected exactly one {kind}, got {len(values)}")
        return values[0]
    begin = one("begin")
    domain = one("clock_domain")
    before, awake, after = domain["args"]
    if not 0 < before <= awake <= after <= domain["ns"] or begin["ns"] < after:
        raise ValueError(".awake is not bracketed by CLOCK_MONOTONIC")
    final = one("runtime_status")
    if final["args"][0] != status or rows[-1]["event"] != "runtime_status":
        raise ValueError("trace terminal status differs from real wait status")
    handlers = [e for e in rows if e["event"] == "primary_handler"]
    second = [e for e in rows if e["event"] == "escalation_handler"]
    if (len(handlers), len(second)) != (int(primary != 0), int(escalation != 0)):
        raise ValueError("post-seal signal inventory mismatch")
    if handlers and handlers[0]["args"][0] != primary or second and second[0]["args"][0] != escalation:
        raise ValueError("post-seal signal value mismatch")
    schema_fields = {
        "trace_schema": 2,
        "begin": begin,
        "clock_domain": domain,
        "runtime_status": final,
        "wait_empty": [e for e in rows if e["event"] == "wait_empty"],
        "wait_empty_detail": wait_details(rows),
    } if schema == 2 else {}
    if control:
        if primary or escalation or any(e["event"] == "within_open" for e in rows):
            raise ValueError("unexpected control signal or deadline")
        return {"events": count, "clock_bracket_ns": after - before, "classification": "fd-admission-control", **schema_fields}
    within = one("within_open")
    actual_deadline, millis, _ = within["args"]
    if millis != 300 or actual_deadline - 300_000_000 < begin["ns"] or actual_deadline - 300_000_000 > within["ns"]:
        raise ValueError("within deadline does not match exact 300ms source/evaluator clock")
    if schema == 2:
        schema_fields["within_open"] = within
    if escalation:
        classification = "escalated-unexpected"
    elif not handlers:
        classification = "no-primary-handler"
    elif primary != 15:
        classification = "unexpected-primary-signal"
    elif handlers[0]["ns"] < actual_deadline:
        classification = "primary-handler-before-deadline"
    else:
        classification = "primary-handler-at-or-after-deadline"
    return {
        "events": count, "clock_bracket_ns": after - before,
        "classification": classification, "deadline_ns": actual_deadline,
        "handler_ns": handlers[0]["ns"] if handlers else None,
        "handler_ns_minus_deadline": handlers[0]["ns"] - actual_deadline if handlers else None,
        "timeout_result": any(e["event"] == "timeout_result" for e in rows),
        "wait_empty": [e for e in rows if e["event"] == "wait_empty"],
        "relay_forward": [e for e in rows if e["event"] == "relay_forward"],
        "stop_body": [e for e in rows if e["event"] == "stop_body"],
        "picked_status": [e for e in rows if e["event"] == "picked_status"],
        "command_expire": [e for e in rows if e["event"] in ("command_expire_begin", "command_expire_end")],
        **schema_fields,
    }


def main():
    if len(sys.argv) != 8:
        raise SystemExit("usage: CAUSAL_PROBE ACF F95 RUST DIAGNOSTIC DIAG_SHA REPORT MODEL_DIRECTORY")
    acf, f95, rust, diag = map(Path, sys.argv[1:5])
    report = Path(sys.argv[6])
    model_directory = Path(sys.argv[7])
    sys.path.insert(0, str(model_directory))
    import sets
    key = "top guarded; no hook; TERM; within 300; sleep 200 0; run 1"
    model = sets.named(key)
    assert model.source() == ORIGINAL and sha(ORIGINAL.encode()) == ORIGINAL_SHA
    assert model.status == 3 and not model.tight and not model.lost and model.out == EXPECTED
    assert not any(line.startswith(key + " | ") for line in (model_directory / "changed.txt").read_text().splitlines())
    tools = dict(zip(ARMS, (acf, f95, rust, diag, diag), strict=True))
    hashes = {arm: sha(tool.read_bytes()) for arm, tool in tools.items()}
    expected = {
        "acf": "f662318fd9ccbe0779e8d2dff03606a534aa34acbd678d94d6bbb1edb158f442",
        "f95": "ce326ec9f4feeb1425f9f288e8f6fb1a49a547516cb103e7026897e0ded7652b",
        "rust": "f9686660f7979bb1007248a260c663f24ce8d44f6965281bf6f90ced1f7737bc",
        "diagnostic-armed": sys.argv[5], "diagnostic-unarmed": sys.argv[5],
    }
    assert hashes == expected and len(set(expected.values())) == 4
    (report / "original.xsh").write_text(ORIGINAL)
    (report / "fd-control.xsh").write_text(CONTROL)
    workers = min(24, 4 * (os.cpu_count() or 1))
    plan = {
        "source": "acf287828320630b8c121a94069d80538362580b", "original_sha256": ORIGINAL_SHA,
        "diagnostic_source": "ed2aa8385560bf1479983ed2f2eca77149e129a1",
        "products": hashes, "samples_per_arm": PER_ARM, "arms": ARMS, "workers": workers,
        "no_retries": True, "no_artificial_delay": True,
        "policy": "Always release HOLD. A diagnostic failure describes this distinct build, not archive qualification.",
    }
    (report / "plan.json").write_text(json.dumps(plan, indent=2) + "\n")
    rows = []
    with tempfile.TemporaryDirectory(prefix="zxsh-ending-causal-") as temp:
        root = Path(temp)
        control = root / "control"
        control.mkdir()
        (control / "script.xsh").write_text(CONTROL)
        row = run(diag, control, True)
        # Preserve the raw control even on refusal. Actual child exec must
        # not retain descriptor 191; the same process still seals its trace.
        with (report / "fd-control.json").open("w") as out:
            json.dump(row, out)
        assert row["status"] == 0 and row["stdout"].split() == ["diagnostic-fd-closed"], row
        control_valid = parse_trace(row["trace"], row["status"], control=True)
        (report / "fd-control-validation.json").write_text(json.dumps(control_valid) + "\n")
        schedule = [(ordinal, ARMS[(ordinal + position) % len(ARMS)])
                    for ordinal in range(PER_ARM) for position in range(len(ARMS))]
        def one(item):
            ordinal, arm = item
            path = root / f"{arm}-{ordinal}"
            path.mkdir()
            (path / "script.xsh").write_text(ORIGINAL)
            result = run(tools[arm], path, arm == "diagnostic-armed")
            result.update(arm=arm, ordinal=ordinal, model_match=result["status"] == 3 and result["stdout"].split() == EXPECTED,
                          wrong_success=result["status"] == 0)
            if arm == "diagnostic-armed":
                try:
                    result["trace_validation"] = parse_trace(result["trace"], result["status"])
                except (ValueError, TypeError) as error:
                    result["trace_invalid"] = str(error)
            return result
        with concurrent.futures.ThreadPoolExecutor(max_workers=workers) as pool:
            for row in pool.map(one, schedule):
                rows.append(row)
                with (report / "events.jsonl").open("a") as out:
                    out.write(json.dumps(row, sort_keys=True) + "\n")
                print(row["arm"], row["ordinal"], row["status"], row.get("trace_validation", {}).get("classification"), row.get("trace_invalid"), flush=True)
    assert len(rows) == PER_ARM * len(ARMS)
    summary = {}
    for arm in ARMS:
        group = [r for r in rows if r["arm"] == arm]
        assert sorted(r["ordinal"] for r in group) == list(range(PER_ARM))
        summary[arm] = {
            "samples": PER_ARM, "model_match": sum(r["model_match"] for r in group),
            "wrong_success": sum(r["wrong_success"] for r in group),
            "timeout": sum(r["status"] is None for r in group),
            "invalid_traces": sum("trace_invalid" in r for r in group),
            "wrong_rows": [{"ordinal": r["ordinal"], "status": r["status"], "trace_validation": r.get("trace_validation")}
                           for r in group if not r["model_match"]],
        }
    (report / "summary.json").write_text(json.dumps({"state": "release-hold-diagnostic-only", "summary": summary}, indent=2) + "\n")
    if summary["diagnostic-armed"]["invalid_traces"]:
        raise SystemExit("invalid diagnostic trace; release hold remains")


if __name__ == "__main__":
    main()
