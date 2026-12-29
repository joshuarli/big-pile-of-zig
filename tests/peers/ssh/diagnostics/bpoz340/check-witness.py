"""Strict evidence admission; no missing or partial observation is a pass."""
import json
import re
import sys
from pathlib import Path

out = Path(sys.argv[1])

def read(name):
    return (out / name).read_text()

def one(lines, prefix):
    rows = [(i, line.split()) for i, line in enumerate(lines) if line.startswith(prefix + " ")]
    assert len(rows) == 1, (prefix, rows)
    i, parts = rows[0]
    return i, dict(field.split("=", 1) for field in parts[1:] if "=" in field)

def check_trace(arm):
    lines = read(arm + "-trace.log").splitlines()
    assert not any(line.startswith("trace-hold:") for line in lines), arm
    _, start = one(lines, "trace-start")
    assert start["mode"] == arm
    identified, child = one(lines, "command-child")
    pid, parent = child["pid"], child["parent"]
    assert child["marker"] == "successful_sigchld_default"
    send_entry, entry = one(lines, "term-send-entry")
    sent, send = one(lines, "term-send")
    delivered, delivery = one(lines, "term-delivery")
    executed, execution = one(lines, "command-exec")
    assert entry == {"sender": parent, "target": pid}, entry
    assert send == {"sender": parent, "target": pid, "result": "0"}, send
    assert delivery["pid"] == pid and delivery["sender"] == parent and delivery["si_code"] == "0", delivery
    assert execution["pid"] == pid
    assert identified < send_entry < min(sent, delivered)
    if arm == "gate":
        held, gate = one(lines, "gate-held")
        released, release = one(lines, "gate-release")
        returned, handler = one(lines, "handler-return")
        assert gate == release == {"pid": pid}
        assert handler == {"pid": pid, "before_exec": "1"}
        assert identified < held < send_entry < sent < released < delivered < returned < executed
        assert delivery["before_exec"] == delivery["caught"] == "1"
        assert execution["after_term"] == execution["after_handler_return"] == "1"
        # A positive liveness observation, not inference from missing exit trace.
        stat = read("gate-command-stat.txt").strip()
        match = re.fullmatch(r"(\d+) \((.+)\) ([A-Z]) .+", stat)
        assert match and match[1] == pid and match[3] not in ("Z", "X"), stat
        assert not any(line.startswith("command-death ") for line in lines), "unexpected terminal event"
        return {"command_pid": pid, "owning_parent": parent, "signal_sent": 1,
                "caught_pre_exec_delivery": True, "handler_return_before_exec": True,
                "post_cancel_live_state": match[3]}
    assert identified < executed < send_entry < delivered
    assert delivery["before_exec"] == "0"
    death, terminal = one(lines, "command-death")
    assert death > delivered and terminal["pid"] == pid
    return {"command_pid": pid, "owning_parent": parent, "signal_sent": 1,
            "delivery_after_exec": True, "terminal": terminal}

natural = read("natural-consumer.log")
assert read("natural-status.txt").strip() == "0"
verdicts = [line for line in natural.splitlines()
            if line.startswith("ssh-peers: dropbear cancel:")]
assert len(verdicts) == 1 and ("PASS" in verdicts[0] or "SKIP" in verdicts[0])
assert read("gate-status.txt").strip() == "0"
assert "ssh-peers: dropbear cancel: SKIP peer ignored one TERM and bounded close" in read("gate-consumer.log")
assert read("observe-status.txt").strip() == "0"
assert "ssh-peers: readiness control observed RxData before original TERM" in read("observe-consumer.log")
assert "ssh-peers: dropbear-ready cancel: PASS" in read("observe-consumer.log")

result = {
    "disposition": "PROVED_CAUGHT_PRE_EXEC_TERM_IN_DISPOSABLE_NATIVE_WITNESS",
    "natural_untraced_original": verdicts[0],
    "deterministic_original": check_trace("gate"),
    "separate_post_rxdata_control": check_trace("observe"),
    "not_production_closure": True,
}
(out / "admission.json").write_text(json.dumps(result,indent=2)+"\n")
print(json.dumps(result,indent=2))
