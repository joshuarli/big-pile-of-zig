"""Authenticate retained artifacts, extract only the six named binaries."""
import hashlib
import json
from pathlib import Path, PurePosixPath
import shutil
import struct
import subprocess
import sys
import zipfile


def require(ok, message):
    if not ok:
        raise ValueError(message)


def digest(path):
    with path.open("rb") as f:
        return hashlib.file_digest(f, "sha256").hexdigest()


def blob(data):
    return hashlib.sha1(b"blob " + str(len(data)).encode() + b"\0" + data, usedforsecurity=False).hexdigest()


def git(root, *args):
    return subprocess.check_output(["git", "-C", str(root), *args], text=True).strip()


def admit_zip(path, info):
    require(path.is_file() and not path.is_symlink() and path.stat().st_size == info["zip_size"], "archive size/type")
    require(digest(path) == info["zip_sha256"], "archive SHA256")
    z = zipfile.ZipFile(path)
    names = z.namelist()
    require(len(names) == len(set(names)), "duplicate archive member")
    for name in names:
        rel = PurePosixPath(name)
        require(not rel.is_absolute() and ".." not in rel.parts and "\\" not in name, "unsafe archive member")
    require(z.testzip() is None, "archive CRC")
    return z


def static_amd64(path):
    with path.open("rb") as f:
        h = f.read(64)
        require(h[:6] == b"\x7fELF\x02\x01" and struct.unpack_from("<H", h, 18)[0] == 62, "not ELF64 AMD64")
        off = struct.unpack_from("<Q", h, 32)[0]
        size, count = struct.unpack_from("<HH", h, 54)
        require(size == 56 and 0 < count < 4096 and off + size * count <= path.stat().st_size, "malformed ELF headers")
        f.seek(off)
        require(all(struct.unpack_from("<I", f.read(size))[0] != 3 for _ in range(count)), "dynamic interpreter")
    dynamic = subprocess.check_output(["readelf", "-d", str(path)], text=True)
    require("(NEEDED)" not in dynamic, "shared object dependency")


def extract(z, member, out, expected):
    sha, size = expected
    require(z.getinfo(member).file_size == size, "unexpected binary size")
    with z.open(member) as src, out.open("xb") as dst:
        shutil.copyfileobj(src, dst)
    require(digest(out) == sha and out.stat().st_size == size, "binary SHA256")
    static_amd64(out)
    out.chmod(0o755)


def main():
    candidate, reference, product_zip, rust_zip, manifest_path, evidence, tools = map(Path, sys.argv[1:])
    m = json.loads(manifest_path.read_text())
    p, r = m["baseline"], m["reference_artifact"]
    require(git(candidate, "rev-parse", "HEAD") == m["source"] and git(candidate, "rev-parse", "HEAD^{tree}") == m["tree"], "candidate source")
    require(git(reference, "rev-parse", "HEAD") == r["source"], "reference source")
    require(not git(candidate, "status", "--porcelain", "--untracked-files=all") and not git(reference, "status", "--porcelain", "--untracked-files=all"), "dirty source")
    canonical = candidate / f'apps/zxsh/compat/inventory/linux-x86-64-musl/{r["source"]}/reference.json'
    require(blob(canonical.read_bytes()) == r["canonical_receipt_blob"], "canonical reference receipt")
    build = json.loads(canonical.read_text())["provenance"]["build"]
    require(build["container_image"] == m["fixture_image"]
            and digest(reference / "Dockerfile.test") == build["dockerfile_sha256"]
            and digest(reference / "Cargo.lock") == build["cargo_lock_sha256"], "pinned reference build inputs")
    require(blob(canonical.with_name("tests.tsv").read_bytes()) == r["canonical_inventory_blob"], "canonical native inventory")
    passing = candidate / f'apps/zxsh/compat/progress/linux-x86-64-musl/{r["source"]}/passing.txt'
    require(blob(passing.read_bytes()) == r["canonical_passing_blob"], "canonical protected IDs")
    for path, expected in m["fixtures"].items():
        require(blob((reference / path).read_bytes()) == expected["blob"] and digest(reference / path) == expected["sha256"], f"pinned fixture {path}")
    counted = reference / "tests/xsh/coverage-decisions.xsh"
    require(blob(counted.read_bytes()) == m["counted_fixture"]["blob"] and digest(counted) == m["counted_fixture"]["sha256"], "counted original fixture")
    require((reference / "dev/images.lock").read_text().splitlines()[0] == m["fixture_image"], "exact fixture image")
    with admit_zip(product_zip, p) as z:
        require(set(z.namelist()) == {
            "products/zxsh", "products/zxsht", "products/xsh-test-helper",
            "products.sha256", "product.json", "product-abi.log", "bpoz", "fixture",
            "host", "reference-receipt.json", "reference.archive.sha256", "build.log",
            "gates.tsv", "build-only.txt"}, "unexpected retained product members")
        meta = json.loads(z.read("product.json"))
        require(all(meta[k] == v for k, v in {
            "revision": p["source"], "tree": p["tree"], "reference": r["source"],
            "target": p["target"], "optimize": p["optimize"], "native_tests": True,
            "install_path": "/srv/bpoz-q/bpoz/zig-out/bin", "run": str(p["run"]),
            "attempt": "1", "mode": "first"}.items()), "retained product metadata")
        require(z.read("gates.tsv") == b"build\t0\n" and z.read("bpoz").decode().strip() == p["source"], "producer actual status/source")
        require(z.read("product-abi.log").decode().strip() == "static Linux x86-64; zxsh and zxsht musl verified", "producer ABI receipt")
        require(z.read("reference-receipt.json") == canonical.read_bytes() and z.read("reference.archive.sha256").decode().strip() == r["zip_sha256"], "reference artifact binding")
        require(m["fixture_image"] in z.read("fixture").decode(), "fixture image binding")
        expected = {name: row[0] for name, row in p["products"].items()}
        got = {name: sha for sha, name in (line.split() for line in z.read("products.sha256").decode().splitlines())}
        require(expected == got, "product digest receipt")
        bin_dir = tools / "baseline"
        bin_dir.mkdir(parents=True)
        for name, item in p["products"].items():
            extract(z, "products/" + name, bin_dir / name, item)
        for name in ("product.json", "products.sha256", "product-abi.log", "reference-receipt.json", "reference.archive.sha256", "gates.tsv"):
            (evidence / ("baseline-" + name)).write_bytes(z.read(name))
    with admit_zip(rust_zip, r) as z:
        bin_dir = tools / "rust"
        bin_dir.mkdir(parents=True)
        for name, item in r["products"].items():
            extract(z, f'srv/zxsh-reference/xsh/target/{r["target"]}/{r["profile"]}/{name}', bin_dir / name, item)
    require(not git(candidate, "status", "--porcelain", "--untracked-files=all") and not git(reference, "status", "--porcelain", "--untracked-files=all"), "dirty source after extraction")
    (evidence / "reference-products.sha256").write_text("".join(f"{item[0]}  {name}\n" for name, item in r["products"].items()))
    (evidence / "admission.json").write_text(json.dumps({
        "status": "actual_retained_baseline_and_reference_artifact_bytes_admitted_no_build", "product": p, "reference": r,
        "original_producer": meta, "archive_crc": "all members", "static_amd64": "six exact binaries"}, indent=2) + "\n")


if __name__ == "__main__":
    main()
