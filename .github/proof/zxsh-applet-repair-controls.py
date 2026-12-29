"""Focused checked-applet controls for the exact promoted Rust reference."""
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile

target = sys.argv[1]
evidence = Path(sys.argv[2])
ref = Path(sys.argv[3])
candidate = Path(sys.argv[4])
products = (("rust", ref), ("zig", candidate))
header = "[command-signature.tool]\nreviewed-version = 1\npinned-version = 1\ncomplete = true\n"
applet_config = header + "applet = tool.xsh\n"
rejected = "cli main(force: Bool = false) {\n  if not force { print waiting }\n}\n"
repaired = "cli main(force = false) {\n  if !force { print waiting }\n}\n"
ordinary = "let ready = false\nif not ready { print waiting }\n"
ordinary_repaired = "const ready = false\nif !ready { print waiting }\n"
spelling_only = "let ready = false\nif !ready { print waiting }\n"
rule = ["--only", "lint.command-signature"]
advisory = []
ran = 'cli main(force: Bool = false) {\n  run invalid-sentinel-do-not-run\n}\n'
flags = header + "flags = --ok\n"
rows = [
    ("protected-repair", applet_config, "tool.xsh", rejected, None, ["--fix"], 0, "", repaired),
    ("plain-repair", None, "caller.xsh", ordinary, None, ["--fix"], 0, "", ordinary_repaired),
    ("valid-applet-unused", applet_config, "caller.xsh", "print hello\n", ran, [], 0, "", None),
    ("valid-applet-option", applet_config, "caller.xsh", "run tool --force\n", ran, rule, 0, "", None),
    ("wrong-applet-option", applet_config, "caller.xsh", "run tool --invalid\n", ran, rule, 1,
     "err[lint.command-signature]: `tool` rejects these arguments: unknown argument at argv[0]: --invalid", None),
    ("dynamic-applet-option", applet_config, "caller.xsh", "const flag = \"--invalid\"\nrun tool $flag\n", ran, rule, 0, "", None),
    ("stale-applet-advisory", applet_config.replace("pinned-version = 1", "pinned-version = 2"), "caller.xsh",
     "run tool --invalid\n", ran, advisory, 1,
     "warn[lint.command-signature-advisory]: `tool` rejects these arguments: unknown argument at argv[0]: --invalid", None),
    ("wrong-regular-flag", flags, "caller.xsh", "run tool --invalid\n", None, rule, 1,
     "err[lint.command-signature]: `tool` has no listed flag `--invalid`", None),
    ("valid-regular-flag", flags, "caller.xsh", "run tool --ok\n", None, rule, 0, "", None),
    ("bad-applet-ordinary-edit", applet_config, "caller.xsh", ordinary, "print (;\n", ["--fix"], 2,
     "xsht: [command-signature.tool] applet: <fixture>/tool.xsh: the applet does not check cleanly", spelling_only),
    ("bad-config-no-write", applet_config.replace("complete = true", "complete = wrong"), "caller.xsh", ordinary,
     ran, ["--fix"], 2, "xsht: xsht-config.ini [command-signature.tool] 'complete' must be true or false", ordinary),
    ("missing-applet", applet_config, "caller.xsh", "print hello\n", None, rule, 2,
     "xsht: [command-signature.tool] applet: <fixture>/tool.xsh: No such file or directory (os error 2)", None),
    ("invalid-applet-path", applet_config.replace("tool.xsh", "invalid\x00path"), "caller.xsh",
     "print hello\n", None, rule, 2,
     "xsht: [command-signature.tool] applet: applet path contains an embedded NUL byte", None),
    ("nonregular-applet", applet_config, "caller.xsh", "print hello\n", "FIFO", rule, 2,
     "xsht: [command-signature.tool] applet: zxsh.unsupported: <fixture>/tool.xsh: applet signature requires a regular source file", None),
]

def run(label, binary, row, base):
    name, config, entry, original, applet, args, rc, expected, rewritten = row
    path = base / f"{name}-{label}"
    path.mkdir()
    if config is not None:
        (path / "xsht-config.ini").write_text(config)
    if applet == "FIFO":
        os.mkfifo(path / "tool.xsh")
    elif applet is not None:
        (path / "tool.xsh").write_text(applet)
    (path / entry).write_text(original)
    env = {"PATH": str(binary.parent) + ":/usr/bin:/bin", "HOME": str(path), "TMPDIR": str(path), "LC_ALL": "C", "NO_COLOR": "1"}
    result = subprocess.run([binary, "lint", *args, path / entry], cwd=path, env=env, capture_output=True, timeout=25)
    current = (path / entry).read_text()
    diagnostics = result.stderr.decode().replace(str(path), "<fixture>").splitlines()
    reason = [x for x in diagnostics if re.match(r"(err\[|warn\[|xsht: )", x)]
    expected_reason = [] if expected == "" else [expected]
    result_ok = result.returncode == rc and result.stdout == b"" and current == (rewritten or original) and reason == expected_reason
    return {"step": name, "product": label, "expected": [rc, expected_reason, rewritten or original], "status": result.returncode,
            "stderr": diagnostics, "stdout": result.stdout.decode(), "file": current, "accepted": result_ok}

results = []
with tempfile.TemporaryDirectory(prefix="applet-controls-", dir=evidence) as tmp:
    for row in rows:
        for product_label, binary in products:
            if product_label == "rust" and (row[0] in {"nonregular-applet", "invalid-applet-path"} or target == "oracle-only" and not binary.exists()):
                continue
            if target == "oracle-only" and product_label != "rust":
                continue
            results.append(run(product_label, binary, row, Path(tmp)))
result = {"target": target, "executables": {key: hashlib.sha256(path.read_bytes()).hexdigest()
          for key, path in products if path.exists()}, "rows": results}
print(json.dumps(result, indent=2))
(evidence / "checked-applet-controls.json").write_text(json.dumps(result, indent=2) + "\n")
raise SystemExit(0 if results and all(row["accepted"] for row in results) else 1)
