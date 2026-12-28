#!/usr/bin/env python3
"""Capture exactly pinned Rust responses for owned files and non-device paths."""
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile

reference = Path(sys.argv[1]).resolve()
with reference.open("rb") as handle:
    assert hashlib.file_digest(handle, "sha256").hexdigest() == "4c98d578490d755316c8922bc7d582004b96dd26af490d204b3b36361b0b016f"
rows = []
with tempfile.TemporaryDirectory(prefix="bpoz106-block-observe-") as temp:
    directory = Path(temp)
    image = directory / "owned.img"
    image.write_bytes(b"XFSB")
    os.mkfifo(directory / "owned.fifo", 0o600)
    (directory / "alias").symlink_to("owned.img")
    (directory / "loop").symlink_to("loop")
    script = directory / "oracle.xsh"
    for typ in ("block_signatures", "blockdev_info"):
        script.write_text('match linux.'+typ+'(fp"{args[0]}") {\n  Ok(_) => { print "ok" }\n  Err(failure) => { print codec.encode("json", {not_found: failure is NotFound, errno: failure.errno, message: failure.message})? }\n}\n')
        for name in ("owned.img", "alias", "missing", ".", "owned.fifo", "loop"):
            result = subprocess.run([reference, script, directory / name], capture_output=True, timeout=5, check=False)
            assert result.returncode == 0 and not result.stderr, (typ, name, result)
            rows.append({"operation": typ, "path_case":name, "status":result.returncode, "stdout":result.stdout.decode(), "stderr":result.stderr.decode()})
print(json.dumps(rows, indent=2))
