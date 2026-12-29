#!/usr/bin/env python3
"""One disposable receipt replay; never modifies a consumer or candidate."""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile

oracle_path, rust_xsht, candidate_xsht, buildlib, output, revision = sys.argv[1:]
oracle = json.loads(Path(oracle_path).read_text())
output = Path(output)
output.mkdir(parents=True, exist_ok=True)
buildlib = Path(buildlib)
raw = []
strict = {"outside", "outside-entry-no-imports", "outside-dependency"}

def command(tool, argv, cwd, environment):
    result = subprocess.run(
        [tool, "module-graph", *argv], cwd=cwd, env=environment,
        capture_output=True, text=True, timeout=30,
    )
    return {"exit": result.returncode, "stdout": result.stdout, "stderr": result.stderr}

def normalized(result, fixture):
    result = {**result}
    for key in ("stdout", "stderr"):
        result[key] = result[key].replace(str(fixture), "<FIXTURE>")
    return result

def payload(result, revision):
    if result["exit"] != 0 or result["stderr"]:
        return None
    try:
        graph = json.loads(result["stdout"])
        if graph.pop("runtime_revision") != revision:
            return None
        return graph
    except (ValueError, KeyError, TypeError):
        return None

def expected_matches(actual, expected, revision):
    if actual["exit"] != expected["exit"] or actual["stderr"] != expected["stderr"]:
        return False
    if actual["exit"] != 0:
        return actual["stdout"] == expected["stdout"] == ""
    left = payload(actual, revision)
    return left is not None and left == payload(expected, oracle["rust_revision"])

with tempfile.TemporaryDirectory(prefix="module-graph-proof-") as work:
    work = Path(work)
    environment = dict(os.environ)
    environment.pop("XSH_MODULE_PATH", None)
    environment["HOME"] = str(work / "home")
    (work / "home").mkdir()
    for item in oracle["direct"]:
        fixture = work / item["name"]
        fixture.mkdir()
        for path, content in item["files"].items():
            target = fixture / path
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_text(content)
        for path, target in item["links"].items():
            link = fixture / path
            link.parent.mkdir(parents=True, exist_ok=True)
            link.symlink_to(target)
        expand = lambda text: text.replace("<FIXTURE>", str(fixture))
        argv = [expand(arg) for arg in item["argv"]]
        cwd = expand(item["cwd"])
        env = {**environment, **{key: expand(value) for key, value in item["environment"].items()}}
        expected = {key: item[key] for key in ("exit", "stdout", "stderr")}
        rust = normalized(command(rust_xsht, argv, cwd, env), fixture)
        candidate = normalized(command(candidate_xsht, argv, cwd, env), fixture)
        oracle_match = expected_matches(rust, expected, oracle["rust_revision"])
        if item["name"] in strict:
            match = candidate["exit"] == 2 and not candidate["stdout"] and "module is outside the module root" in candidate["stderr"]
            policy = "strict canonical containment; refuse earlier than oracle"
        else:
            match = expected_matches(candidate, expected, revision)
            policy = "exact parity except build revision"
        raw.append({"name": item["name"], "policy": policy, "oracle_match": oracle_match,
                    "match": match, "expected": expected, "rust": rust, "candidate": candidate})
    for label, root, entry in [
        ("buildlib-tool-install", buildlib / "src/buildlib/xsh", "tool_install.xsh"),
        ("buildlib-tools-install", buildlib / "src/buildlib/xsh", "tools_install.xsh"),
    ]:
        argv = ["--root", str(root), "--entry", entry, "--format", "json"]
        rust = command(rust_xsht, argv, str(buildlib), environment)
        candidate = command(candidate_xsht, argv, str(buildlib), environment)
        left = payload(rust, oracle["rust_revision"])
        right = payload(candidate, revision)
        agrees = left is not None and left == right
        if label == "buildlib-tool-install":
            agrees = agrees and len(left["modules"]) == 7
        if label == "buildlib-tools-install":
            agrees = agrees and len(left["modules"]) == 8
        raw.append({"name": label, "policy": "actual unmodified Buildlib graph",
                    "oracle_match": left is not None, "match": agrees, "rust": rust, "candidate": candidate})
(output / "module-graph.json").write_text(json.dumps(raw, indent=2) + "\n")
for row in raw:
    print(f"{row['name']}: oracle={row['oracle_match']} candidate={row['match']}")
print(f"{sum(row['match'] and row['oracle_match'] for row in raw)}/{len(raw)} controls")
raise SystemExit(0 if all(row["match"] and row["oracle_match"] for row in raw) else 1)
