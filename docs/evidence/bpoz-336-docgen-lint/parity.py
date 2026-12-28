import hashlib
import pathlib
import subprocess
import sys

stage = pathlib.Path(sys.argv[1]).resolve()
base = pathlib.Path(sys.argv[2]).resolve()
candidate = pathlib.Path(sys.argv[3]).resolve()
fixture = stage / "fixtures"
fixture.mkdir(exist_ok=True)
output = fixture / "out"
badsrc = fixture / ("malformed-" + "long-" * 18 + ".zig")
badsrc.write_text("pub const bad = ;\n")
oksrc = fixture / "reference.zig"
oksrc.write_text("/// A documented number.\npub const answer: u8 = 42;\n\n/// Doubles x.\npub fn twice(x: u8) u8 { return x * 2; }\n")
missing = fixture / "missing.zig"
fileout = fixture / "not-a-directory"
fileout.write_text("not a directory")
def paths(src=oksrc, out=output):
    return ["--root", str(src), "--out", str(out)]

cases = [
    ("help", ["--help"], 0, None),
    ("version", ["--version"], 0, None),
    ("missing root", [], 2, None),
    ("missing root value", ["--root"], 2, None),
    ("unknown option", ["--unknown"], 2, None),
    ("unexpected argument", ["extra"], 2, None),
    ("unknown format", paths() + ["--format", "markdown"], 2, None),
    ("input absent", paths(missing), 1, None),
    ("parse diagnostics", paths(badsrc), 1, None),
    ("output unwritable", paths(out=fileout), 1, None),
    ("render html", paths() + ["--format", "html"], 0, output / "index.html"),
    ("render json", paths() + ["--format", "json"], 0, output / "api.json"),
]
for label, argv, expected, artifact in cases:
    receipts = []
    for binary in [base, candidate]:
        if artifact is not None and artifact.exists():
            artifact.unlink()
        r = subprocess.run([binary, *argv], capture_output=True, timeout=15)
        assert r.returncode == expected, (label, binary.name, r.returncode, r.stdout, r.stderr)
        created = None if artifact is None else artifact.read_bytes()
        receipts.append((r.returncode, r.stdout, r.stderr, created))
    assert receipts[0] == receipts[1], (label, receipts)
    if label == "parse diagnostics":
        assert receipts[0][2].count(b"\n") == 1 and b"docgen: " in receipts[0][2] and str(badsrc).encode() in receipts[0][2], receipts[0]
    digest = "-" if receipts[0][3] is None else hashlib.sha256(receipts[0][3]).hexdigest()
    print(f"{label}: status={expected} stdout={len(receipts[0][1])} stderr={len(receipts[0][2])} artifact-sha256={digest}")

if pathlib.Path("/dev/full").exists():
    for label, argv, redirected, status in [
        ("failed stdout sink", ["--help"], "stdout", 0),
        ("failed stderr sink", ["--unknown"], "stderr", 2),
    ]:
        for binary in [base, candidate]:
            with open("/dev/full", "wb") as sink:
                r = subprocess.run([binary, *argv], timeout=15, **{redirected: sink})
            assert r.returncode == status, (label, binary.name, r.returncode)
        print(f"{label}: status={status}")

# The repaired helper is used in all four stdout paths, not only --help.
# A dead stdout descriptor must leave --version and a successful document
# generation at status 0; the generated artifact remains byte-identical.
if pathlib.Path("/dev/full").exists():
    for label, argv, artifact in [
        ("failed stdout version", ["--version"], None),
        ("failed stdout HTML status", paths() + ["--format", "html"], output / "index.html"),
        ("failed stdout JSON status", paths() + ["--format", "json"], output / "api.json"),
    ]:
        receipts = []
        for binary in [base, candidate]:
            if artifact is not None and artifact.exists():
                artifact.unlink()
            with open("/dev/full", "wb") as sink:
                result = subprocess.run([binary, *argv], stdout=sink, stderr=subprocess.PIPE, timeout=15)
            assert result.returncode == 0, (label, binary, result.returncode, result.stderr)
            produced = artifact.read_bytes() if artifact is not None else None
            receipts.append((result.returncode, result.stderr, produced))
        assert receipts[0] == receipts[1], (label, receipts)
        digest = "-" if receipts[0][2] is None else hashlib.sha256(receipts[0][2]).hexdigest()
        print(f"{label}: status=0 artifact-sha256={digest}")

