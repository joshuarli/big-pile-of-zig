"""Actual process/status and typed command controls; not a native or promotion receipt."""
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import subprocess
import sys

SOURCE = "4364e55286926737a588924c3dcd730add89d0f5"
TREE = "75717799e4ce89bf2067c81cd5caf162e534336a"
REFERENCE = "b29303014216eda9e3ec3625f37d1b89d9003c34"
RUST = "f9686660f7979bb1007248a260c663f24ce8d44f6965281bf6f90ced1f7737bc"
# Exact locally executed pinned-Rust oracle; cwd and executable path normalized only.
CASES = json.loads("[{\"id\":\"wait-copy-worker\",\"source\":\"let first = wait (spawn run /bin/true ?) ?\\nlet second = wait (spawn run /bin/true ?) ?\\nlet third = run.status /bin/true\\nlet copies = [first, first, second, third] |> par-map(jobs: 2) { |s| s }\\nprint f\\\"{first == first} {first == second} {first == third} {copies[0] == first} {copies[1] == first} {copies[0] == copies[1]} {copies[2] == second} {copies[3] == third}\\\"\\nlet p = run /bin/false | run /bin/true\\nlet q = run /bin/false | run /bin/true\\nprint f\\\"{p == p} {p == q} {p.segments[0] == p.segments[0]} {p.segments[0] == q.segments[0]}\\\"\\n\",\"source_sha256\":\"80a6dfc49d8c8a879645001ef29387e97a156b871ff98cf78ab4073886ddc51e\",\"status\":0,\"stdout\":\"true false false true true true true true\\ntrue false true true\\n\",\"stderr\":\"\"},{\"id\":\"exec-status-identity\",\"source\":\"let invalid = run.status ./bad-exec\\nlet repeated = run.status ./bad-exec\\nlet different = run.status ./other-exec\\nlet missing = run.status ./missing\\nlet nonexec = run.status ./not-exec\\nprint f\\\"{invalid.kind} {invalid == repeated} {invalid == different} {invalid == missing} {invalid == nonexec}\\\"\\nprint f\\\"{missing == run.status ./missing} {missing == run.status ./other-missing}\\\"\\nmatch invalid.exit_code() {\\n    Ok(code) => print f\\\"unexpected {code}\\\"\\n    Err(failure) => print $failure.message\\n}\\n\",\"source_sha256\":\"67f174c451398a347243419f1be6051fb3cd030dccc78332ff2062813dab3d65\",\"status\":0,\"stdout\":\"exec true false false false\\ntrue false\\nthe program did not start: executable format error\\n\",\"stderr\":\"\"},{\"id\":\"exec-format-reject\",\"source\":\"run ./bad-exec ?\\n\",\"source_sha256\":\"151915e67696874a3892cd27a09e977c159f0ac9ec01bea51340f2a1b9ae7366\",\"status\":3,\"stdout\":\"\",\"stderr\":\"err: exec-format: `./bad-exec` failed to execute: executable format error\\ncwd: <FIXTURE>\\nargv: ./bad-exec\\nexecutable: <EXECUTABLE>\\nat <FIXTURE>/exec-format-reject.xsh:1:1-1:15\\n\"},{\"id\":\"nonexec-reject\",\"source\":\"run ./not-exec ?\\n\",\"source_sha256\":\"31ab94730111e5375706e47d3160e6006f801e695f27f4fcc276559544f03199\",\"status\":3,\"stdout\":\"\",\"stderr\":\"err: not-executable: `./not-exec` failed to execute: path is not an executable file\\ncwd: <FIXTURE>\\nargv: ./not-exec\\nexecutable: <EXECUTABLE>\\nat <FIXTURE>/nonexec-reject.xsh:1:1-1:15\\n\"},{\"id\":\"not-found-reject\",\"source\":\"run ./missing ?\\n\",\"source_sha256\":\"d56366873c211c20d79bfc00f0239ce288393317a6a690bc93b85cc313833f99\",\"status\":3,\"stdout\":\"\",\"stderr\":\"err: not-found: `./missing` failed to execute: executable not found: \\\"./missing\\\"\\ncwd: <FIXTURE>\\nargv: ./missing\\nexecutable: <EXECUTABLE>\\nat <FIXTURE>/not-found-reject.xsh:1:1-1:14\\n\"},{\"id\":\"typed-splice-question\",\"source\":\"proc show(parts: List[Str]) -> Result[Unit] {\\n  run /bin/echo @parts?? ?\\n  let out = run.bytes /bin/echo ?? ?\\n  print f\\\"{out.len()}\\\"\\n  for line in run.stream --text /bin/echo (parts[0])?? { print $line }\\n  Ok()\\n}\\nshow([\\\"x\\\", \\\"y\\\"])?\\n\",\"source_sha256\":\"3a3617cc60aea3568787cadc29fa8736d8d8d34430bfb5985271cc1267ae78b2\",\"status\":0,\"stdout\":\"x y ??\\n3\\nx ??\\n\",\"stderr\":\"\"},{\"id\":\"stream-invalid-single-question\",\"source\":\"proc show(parts: List[Str]) -> Result[Unit] {\\n  run /bin/echo @parts?? ?\\n  let out = run.bytes /bin/echo ?? ?\\n  print f\\\"{out.len()}\\\"\\n  for line in run.stream --text /bin/echo (parts[0])?? ? { print $line }\\n  Ok()\\n}\\nshow([\\\"x\\\", \\\"y\\\"])?\\n\",\"source_sha256\":\"c8cf84f3476a18134b516ce6928ca8db65c1a414709c1cf37405e9285a7aa898\",\"status\":2,\"stdout\":\"\",\"stderr\":\"err[parse.expected-token]: expected `{` to start block\\n  <FIXTURE>/stream-invalid-single-question.xsh:5:56\\n    for line in run.stream --text /bin/echo (parts[0])?? ? { print $line }\\n                                                         ^ expected `{` to start block\\n\"}]")

def digest(path):
    with path.open("rb") as f:
        return hashlib.file_digest(f, "sha256").hexdigest()

def require(condition, detail):
    if not condition:
        raise ValueError(detail)

def snapshot(root):
    return {p.relative_to(root).as_posix(): [p.stat().st_mode, digest(p) if p.is_file() else None]
            for p in root.rglob("*")}

def observe(parity, binary, case, work):
    work.mkdir()
    for name, mode in (("bad-exec", 0o700), ("other-exec", 0o700), ("not-exec", 0o600)):
        path = work / name
        path.write_bytes(b"not a native executable\n")
        path.chmod(mode)
    script = work / (case["id"] + ".xsh")
    source = case["source"].encode()
    require(hashlib.sha256(source).hexdigest() == case["source_sha256"], "fixture changed")
    script.write_bytes(source)
    env = {"PATH": "/usr/bin:/bin", "HOME": str(work), "TMPDIR": str(work),
           "LC_ALL": "C", "XSH_PREPARED_CACHE": "off"}
    before = snapshot(work)
    child = subprocess.Popen([str(binary), str(script)], cwd=work, env=env, stdin=subprocess.DEVNULL,
                             stdout=subprocess.PIPE, stderr=subprocess.PIPE, start_new_session=True,
                             restore_signals=True)
    problems = []
    result = parity.collect(child, 25.0, problems)
    def normalized(data):
        return data.replace(os.fsencode(work), b"<FIXTURE>").replace(os.fsencode(binary), b"<EXECUTABLE>")
    after = snapshot(work)
    return {"status": result.status, "stdout": normalized(result.stdout).decode(),
            "stderr": normalized(result.stderr).decode(), "stdout_hex": result.stdout.hex(),
            "stderr_hex": result.stderr.hex(), "problems": problems,
            "watchdog_only": result.watchdog_only, "effects_unchanged": before == after}

def contract(row):
    return (row["status"], row["stdout"], row["stderr"])

def main():
    checkout, reference, candidate, output = map(Path, sys.argv[1:])
    require(subprocess.check_output(["git", "-C", str(checkout), "rev-parse", "HEAD"], text=True).strip() == SOURCE,
            "wrong source")
    require(subprocess.check_output(["git", "-C", str(checkout), "rev-parse", "HEAD^{tree}"], text=True).strip() == TREE,
            "wrong tree")
    require(digest(reference) == RUST, "bad Rust oracle")
    require(subprocess.check_output([str(candidate), "--version"], text=True).strip().endswith("(" + SOURCE + ")"),
            "candidate revision")
    sys.path.insert(0, str(checkout / "scripts"))
    spec = importlib.util.spec_from_file_location("parity_212", checkout / "scripts/zxsh-parity.py")
    parity = importlib.util.module_from_spec(spec)
    sys.modules[spec.name] = parity
    spec.loader.exec_module(parity)
    receipt = {"source": SOURCE, "tree": TREE, "reference": REFERENCE,
               "executables": {"rust": digest(reference), "zig": digest(candidate)}, "rows": []}
    ids = {c["id"] for c in CASES}
    require(len(ids) == len(CASES) == 7, "bad direct case inventory")
    for case in CASES:
        root = output / case["id"]
        root.mkdir()
        rust = observe(parity, reference, case, root / "rust")
        zig = observe(parity, candidate, case, root / "zig")
        valid = all(not row["problems"] and not row["watchdog_only"] and row["effects_unchanged"]
                    for row in (rust, zig))
        accepted = valid and contract(rust) == contract(case) == contract(zig)
        receipt["rows"].append({"id": case["id"], "source_sha256": case["source_sha256"],
                                "expected": case, "rust": rust, "zig": zig, "accepted": accepted})
        (output / "direct-status-controls.json").write_text(json.dumps(receipt, indent=2) + "\n")
        print(case["id"], "match" if accepted else "different", flush=True)
    require(len(receipt["rows"]) == 7 and all(row["accepted"] for row in receipt["rows"]),
            "direct status/parser contract")
if __name__ == "__main__":
    main()
