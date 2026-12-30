"""Check actual exported support closure; not a generated package test."""
import hashlib
import json
from pathlib import Path
import sys

root = Path(sys.argv[1]).resolve()
support = root / "c-translation"
manifest = json.loads((root / "manifest.json").read_text())
expected = {
    "url": "https://codeberg.org/ziglang/translate-c/archive/97e75c54c6a70c7edd0f80ed138c7501f7e6bfdb.tar.gz",
    "hash": "translate_c-3.0.0-dev.5-Q_BUWrNrBwAUdJRx9GiviM-EpTLd5J3WfRCBdKTnevvD",
    "lazy": True,
}
assert manifest["c-translation"]["dependencies"] == {"translate_c": expected}
for file, digest in {
    "build.zig": "8b5a4eb276669e858257bfa3372ea08d1d20f8e8edafe278e60211a0b82bd024",
    "src/Translator.zig": "a329049c4864d0b5502e9c215de199dee4602cfd8a6564ee959b063033529625",
    "LICENSE": "5c537d6853e005298a285d508cff9ac7192cea23576c840d485b2b586a7ff177",
}.items():
    assert hashlib.sha256((support / file).read_bytes()).hexdigest() == digest, file
assert expected["url"] in (support / "build.zig.zon").read_text()
assert expected["hash"] in (support / "build.zig.zon").read_text()
for package in ("crypto", "tls", "datetime", "fastmem", "walk", "websocket"):
    edge = manifest[package]["dependencies"]["c_translation"]
    assert edge == {"path": "../c-translation", "lazy": False}, (package, edge)
    assert (root / package / edge["path"]).resolve() == support
    assert '.path = "../c-translation"' in (root / package / "build.zig.zon").read_text()
print("exported six library support edges and exact provider identity")
