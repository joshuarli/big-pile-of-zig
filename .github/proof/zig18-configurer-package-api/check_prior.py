"""Authenticate prior provider proof without reexecuting any archived binary."""
from pathlib import Path
import hashlib
import sys
import zipfile

p, expected_file, output_file = map(Path, sys.argv[1:])
raw = p.read_bytes()
assert len(raw) == 4381993
assert hashlib.sha256(raw).hexdigest() == "09770d785e66c831456e17d200209031a90b3a87a75062ac409db211a6e917bb"
with zipfile.ZipFile(p) as z:
    assert len(z.infolist()) == 191 and z.testzip() is None
    source = z.read("source.txt").decode()
    assert "driver=8c33e89ffcb8a77aca15250bbe44659695f89c65\n" in source
    assert "candidate=898d18a2ad74be39c0372e2a4928562a5d9a0a58\n" in source
    assert "candidate_tree=b3a0dc27bbff72f4d00635f33e2de2987ea9f044\n" in source
    assert "baseline=8b0ea4c62c5fdf7ce8bc4af2779e6ac18e2d10dc\n" in source
    assert z.read("disposition") == b"HOLD\n"
    for stage in ("stable-baseline-inventory", "stable-native-fixture", "stable-explicit-musl-fixture",
                  "stable-cross-fixture", "stable-candidate-inventory", "stable-inventory-compare",
                  "dev-aro-fetch", "dev-translate-fetch", "dev-native-fixture", "dev-explicit-musl-fixture",
                  "dev-cross-fixture", "exported-support"):
        assert z.read(stage + ".exit") == b"0\n", stage
    assert z.read("development-inventory.exit") == b"1\n"
    assert z.read("development.build-help.exit") == b"0\n"
    err = z.read("development.build-help.err")
    assert b"libs/encoding/gen/layouts/japanese_paged.zig:40" in err
    assert b"libs/encoding/gen/layouts/runs.zig:128" in err
    assert b"ambiguous operator precedence" in err
    assert z.read("dev-aro-fetch.out") == b"aro-0.2.0-dev-zsf.3-JSD1QqUaOgBWxRm3QCfVPv0vuSN5mIDDDzx_ykLGQyp9\n"
    assert z.read("dev-translate-fetch.out") == b"translate_c-3.0.0-dev.5-Q_BUWrNrBwAUdJRx9GiviM-EpTLd5J3WfRCBdKTnevvD\n"
    for arm in ("stable", "dev"):
        for target in ("native", "x86_64-linux-musl", "aarch64-linux-musl"):
            prefix = f"{arm}-{target}-products/"
            manifest = z.read(prefix + "SHA256SUMS").decode().splitlines()
            assert len(manifest) == 5
            for line in manifest:
                digest, name = line.split()
                assert hashlib.sha256(z.read(prefix + name)).hexdigest() == digest
            for name in ("bare-probe", "linked-probe"):
                label = b"CROSS_COMPILE_ONLY\n" if target == "aarch64-linux-musl" else b"NATIVE_EXECUTION_PASS\n"
                assert z.read(prefix + name + ".run") == label
    steps = z.read("stable-baseline.steps")
    assert steps == z.read("stable-baseline.unique-steps") == z.read("stable-candidate.steps") == z.read("stable-candidate.unique-steps")
    assert steps == expected_file.read_bytes()
    assert hashlib.sha256(steps).hexdigest() == "e27cd32eb97b4a5bcc689f587b8ceca212a8390ea0c736d014b0ed3a4b450bca"
    ids = steps.splitlines()
    assert len(ids) == 56 and ids == sorted(set(ids))
    output_file.write_bytes(steps)
print("prior provider receipts verified; exact 56 stable package IDs retained; no fixture rerun")
