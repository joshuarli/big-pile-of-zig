"""Exact additional native fixture subset; same graph-built products only."""
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys


def require(ok, why):
    if not ok:
        raise ValueError(why)


def digest(path):
    with path.open("rb") as f:
        return hashlib.file_digest(f, "sha256").hexdigest()


def blob(path):
    b = path.read_bytes()
    return hashlib.sha1(b"blob " + str(len(b)).encode() + b"\0" + b, usedforsecurity=False).hexdigest()


def git(root, *argv):
    return subprocess.check_output(["git", "-C", str(root), *argv], text=True).strip()


def main():
    candidate, reference, manifest, output = map(Path, sys.argv[1:])
    m = json.loads(manifest.read_text())
    require(os.geteuid() == os.getegid() == 1000 and "CapEff:\t0000000000000000" in Path("/proc/self/status").read_text(), "fixture authority")
    require(not output.exists() and not output.is_symlink(), "output must be absent")
    output.mkdir(mode=0o700)
    require(git(candidate, "rev-parse", "HEAD") == m["source"] and git(candidate, "rev-parse", "HEAD^{tree}") == m["tree"], "candidate identity")
    require(git(reference, "rev-parse", "HEAD") == "b29303014216eda9e3ec3625f37d1b89d9003c34", "reference identity")
    require(not git(candidate, "status", "--porcelain", "--untracked-files=all") and not git(reference, "status", "--porcelain", "--untracked-files=all"), "source dirty")
    rows = m["native_exact"]
    ids = m["extra_native20"]
    eligible = {row["id"] for row in rows if not row["held"]}
    require(len(ids) == len(set(ids)) == 20 and set(ids) <= eligible, "exact additional selection")
    paths = sorted({i.split("::")[0] for i in ids})
    require(set(paths) == {"tests/xsh/repeat.xsh", "tests/xsh/formatter-layout.xsh", "tests/xsh/named-argument-spreading.xsh", "tests/xsh/grep-tool.xsh"}, "extra fixture scope")
    cand_bin = candidate / "zig-out/bin"
    ref_bin = reference / "target/x86_64-unknown-linux-musl/verification"
    sums = dict((name, sha) for sha, name in (line.split() for line in Path("/srv/bpoz-q/evidence/products.sha256").read_text().splitlines()))
    ref_sums = {"xsh": "f9686660f7979bb1007248a260c663f24ce8d44f6965281bf6f90ced1f7737bc", "xsht": "31195b588f95abbe7d0a9678a82fcfe165e9e5ca032b5eac3f4054b7f39a0b6c", "xsh-test-helper": "dae281e5b2e8028673de55191186ac8995d98ffb05a71364546f5fe786bc24c1"}
    require(set(sums) == {"zxsh", "zxsht", "xsh-test-helper"}, "graph product set")
    def verify(base, expected):
        for name, sha in expected.items():
            p = base / name
            require(p.is_file() and not p.is_symlink() and digest(p) == sha, f"wrong executable {name}")
    verify(cand_bin, sums)
    verify(ref_bin, ref_sums)
    outcome = {}
    for arm, base, expected in (("rust", ref_bin, ref_sums), ("zig", cand_bin, sums)):
        work = output / arm
        work.mkdir()
        project, bins, home, temp = (work / x for x in ("project", "bin", "home", "tmp"))
        for d in (project, bins, home, temp):
            d.mkdir(mode=0o700)
        for path in paths:
            src = reference / path
            require(src.is_file() and not src.is_symlink() and blob(src) == m["native_fixture_blobs"][path], f"fixture drift {path}")
            dest = project / path
            dest.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(src, dest)
        for name in expected:
            shutil.copy2(base / name, bins / name)
        if arm == "zig":
            shutil.copy2(bins / "zxsh", bins / "xsh")
            shutil.copy2(bins / "zxsht", bins / "xsht")
        aliases = {"xsh": expected["zxsh" if arm == "zig" else "xsh"], "xsht": expected["zxsht" if arm == "zig" else "xsht"], "xsh-test-helper": expected["xsh-test-helper"]}
        verify(bins, aliases)
        ids_path, events = work / "ids.json", work / "events.jsonl"
        ids_path.write_text(json.dumps(ids) + "\n")
        args = [str(bins / "xsht"), "test", "--jobs", "1", "--exact-ids-file", str(ids_path), "--events-jsonl", str(events)]
        env = {"HOME": str(home), "TMPDIR": str(temp), "PATH": f"{bins}:/usr/local/bin:/usr/bin:/bin", "LC_ALL": "C", "XSH_PREPARED_CACHE": "off"}
        (work / "argv.json").write_text(json.dumps(args) + "\n")
        with (work / "native.stdout").open("wb") as so, (work / "native.stderr").open("wb") as se:
            try:
                status = subprocess.run(args, cwd=project, env=env, stdout=so, stderr=se, timeout=240).returncode
            except subprocess.TimeoutExpired:
                status = 124
        (work / "native.status").write_text(f"{status}\n")
        verify(bins, aliases)
        verify(base, expected)
        try:
            require(events.is_file() and not events.is_symlink(), "events absent")
            data = [json.loads(line) for line in events.read_text().splitlines()]
            starts = [x for x in data if x["event"] == "run_started"]
            begins = [x for x in data if x["event"] == "case_started"]
            done = [x for x in data if x["event"] == "case_finished"]
            ends = [x for x in data if x["event"] == "run_finished"]
            accepted = (status == 0 and len(starts) == len(ends) == 1 and sorted(starts[0]["selected"]) == sorted(ids)
                        and sorted(x["case_id"] for x in begins) == sorted(ids)
                        and sorted(x["case_id"] for x in done) == sorted(ids)
                        and all(x["outcome"] == "passed" for x in done)
                        and ends[0]["selected"] == ends[0]["completed"] == len(ids) and ends[0]["status"] == 0
                        and len({x["run_id"] for x in data}) == 1 and all(x["schema"] == 1 for x in data))
        except (OSError, ValueError, KeyError, TypeError):
            accepted = False
        outcome[arm] = {"status": status, "accepted": accepted}
    verify(cand_bin, sums)
    verify(ref_bin, ref_sums)
    require(not git(candidate, "status", "--porcelain", "--untracked-files=all") and not git(reference, "status", "--porcelain", "--untracked-files=all"), "source dirty after")
    (output / "result.json").write_text(json.dumps({"source": m["source"], "tree": m["tree"], "ids": ids, "outcomes": outcome, "product_hashes_unchanged": True}, indent=2) + "\n")
    return 0 if all(x["accepted"] for x in outcome.values()) else 1


if __name__ == "__main__":
    raise SystemExit(main())
