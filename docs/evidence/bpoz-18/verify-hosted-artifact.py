from zipfile import ZipFile
import hashlib
import json
from pathlib import PurePosixPath
import sys

path = sys.argv[1]
revision = "1d0242bb682fb687d68314ebbffd3d2e331018c6"
archive_digest = hashlib.sha256(open(path, "rb").read()).hexdigest()
assert archive_digest == "72d41dd8b57e92f8a8f372afc557d69a51fef05181faaa392038652e1e689323"
with ZipFile(path) as z:
    names = z.namelist()
    assert len(names) == len(set(names)) and z.testzip() is None
    assert all(not PurePosixPath(n).is_absolute() and ".." not in PurePosixPath(n).parts for n in names)
    r = json.loads(z.read("receipt.json"))
    assert r["schema"] == 1 and r["revision"] == revision
    assert r["package_dirs"] == 52 and r["api_json_count"] == 66 and r["primary"] == 51 and r["secondary"] == 15
    actual = set(n.removeprefix("installed/docs/") for n in names if n.startswith("installed/docs/"))
    expected = {p["file"] for p in r["records"]} | {p["file"] for p in r["sqlite"]}
    assert len(r["records"]) == 66 and len(r["sqlite"]) == 2 and len(expected) == 68
    assert len({n.split("/")[0] for n in expected}) == 52 and actual == expected
    assert set(names) - {"installed/docs/" + n for n in expected} == {"build.log", "check.py", "image-id.txt", "receipt.json", "zig-version.txt"}
    total_symbols = total_bytes = 0
    repo_url = "https://github.com/joshuarli/big-pile-of-zig"
    for p in r["records"]:
        data = z.read("installed/docs/" + p["file"])
        assert len(data) == p["bytes"] and hashlib.sha256(data).hexdigest() == p["sha256"], p["file"]
        obj = json.loads(data)
        assert obj["schema_version"] == 1 and not obj["diagnostics"] and len(obj["symbols"]) == p["symbols"] and p["symbols"] > 0
        meta = obj["package"]
        assert meta["rev"] == revision and meta["repo_url"] == repo_url and meta["root"] == p["root"]
        assert all(not PurePosixPath(s["file"]).is_absolute() and ".." not in PurePosixPath(s["file"]).parts and s["line"] > 0 for s in obj["symbols"])
        total_symbols += p["symbols"]
        total_bytes += len(data)
    assert total_symbols == r["symbols"] == 33158 and total_bytes == r["json_bytes"]
    sqlite_identities = {
        "sqlite3/README.md": "ec912bf38432fedde6afe48bab3ca45d9ade3001e5e2f1630ce48839408467f8",
        "sqlite3/sqlite3.h": "d6c84557261893439b341d2e6c35187ae3ea24fbfd843ad94616f72d89242b8c",
    }
    assert set(sqlite_identities) == {p["file"] for p in r["sqlite"]}
    for p in r["sqlite"]:
        data = z.read("installed/docs/" + p["file"])
        assert len(data) == p["bytes"] and hashlib.sha256(data).hexdigest() == p["sha256"] == sqlite_identities[p["file"]]
    compiler = z.read("zig-version.txt").decode().strip()
    native_image = z.read("image-id.txt").decode().strip()
    assert compiler == "0.17.1"
    assert native_image == "sha256:267df11f2e0e97b3d7827567c70d3694be1d1967190d4499c55cbaaf1a034939"
    build_log = z.read("build.log")
    assert b"Build Summary: 138/138 steps succeeded" in build_log
    assert b"verified 52 dirs / 66 API refs / 33158 symbols" in build_log
    out = {"schema": 1, "source_revision": revision,
           "artifact_sha256": archive_digest, "artifact_bytes": len(open(path, "rb").read()),
           "record_sha256": hashlib.sha256(z.read("receipt.json")).hexdigest(),
           "build_log_sha256": hashlib.sha256(build_log).hexdigest(),
           "compiler": compiler, "qualification_image": native_image,
           "zip_entries": len(names), "verified_docs_files": len(expected),
           "verified_package_dirs": 52, "verified_api_json": 66,
           "verified_symbols": total_symbols, "verified_json_bytes": total_bytes,
           "sqlite_sha256": sqlite_identities}
    print(json.dumps(out, indent=2))
