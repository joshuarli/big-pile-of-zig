"""Authenticate exact source and materialize only the unit build overlay."""
import hashlib
import json
import pathlib
import shutil
import subprocess
import sys

source, reference, driver, receipt = map(pathlib.Path, sys.argv[1:])
source, reference, driver, receipt = [p.resolve() for p in (source, reference, driver, receipt)]
selection = json.loads((driver / "selection.json").read_text())

def git(repo, *args):
    return subprocess.check_output(["git", "-C", str(repo), *args], text=True).strip()

def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()

def regular(path):
    assert path.is_file() and not path.is_symlink(), str(path)

assert git(source, "rev-parse", "HEAD") == selection["source"]
assert git(source, "rev-parse", "HEAD^{tree}") == selection["tree"]
assert git(reference, "rev-parse", "HEAD") == selection["reference"]
assert not git(source, "status", "--porcelain", "--untracked-files=all")
assert not git(reference, "status", "--porcelain", "--untracked-files=all")
for path, blob in selection["source_blobs"].items():
    file = source / path
    regular(file)
    assert git(source, "hash-object", path) == blob, path
assert sha(source / "docs/evidence/raw/bpoz291-b293-scratch-denominator.json") == selection["oracle_sha256"]
for path, fixture in selection["fixtures"].items():
    file = reference / path
    regular(file)
    assert git(reference, "hash-object", path) == fixture["blob"], path
    assert sha(file) == fixture["sha256"], path

# Save exact fixture bytes and overlay inputs before build, even if later red.
retained = receipt / "overlay"
retained.mkdir()
shutil.copyfile(driver / "selection.json", receipt / "selection.json")
shutil.copyfile(source / "apps/zxsh/build.zig", retained / "app-build.before")
shutil.copyfile(driver / "app-build.zig", retained / "app-build.zig")
assert git(source, "hash-object", str(retained / "app-build.zig")) == selection["overlay_build_blob"]
assert sha(retained / "app-build.zig") == selection["overlay_build_sha256"]
# Exact additive proof-only step after app imports; no other build edits.
old = (retained / "app-build.before").read_bytes()
new = (retained / "app-build.zig").read_bytes()
anchor = b"    const root = b.createModule(.{\n"
assert old.count(anchor) == new.count(anchor) == 1
start = new.index(b"    // In-process selected source admission proof,")
end = new.index(anchor)
assert new[:start] + new[end:] == old
assert new[start:end].count(b"b.addTest(") == 1
assert b'b.addInstallBinFile(selected_worker_unit.getEmittedBin(), "selected-worker-unit")' in new[start:end]
assert b"test_paths" not in new[start:end].replace(b"or test_paths dependency.", b"")
subprocess.run(["diff", "-u", str(retained / "app-build.before"), str(retained / "app-build.zig")], stdout=(receipt / "overlay.diff").open("w"), check=False)

shutil.copyfile(retained / "app-build.zig", source / "apps/zxsh/build.zig")
proof = source / "apps/zxsh/src/selected_worker_probe.zig"
assert not proof.exists() and not proof.is_symlink()
frozen_probe = source / ".github/proof/scratch-denominator/selected_worker_probe.zig"
shutil.copyfile(frozen_probe, retained / "selected_worker_probe.before")
shutil.copyfile(driver / "selected_worker_probe.zig", proof)
assert git(source, "hash-object", str(proof)) == selection["overlay_probe_blob"]
assert sha(proof) == selection["overlay_probe_sha256"]
before = frozen_probe.read_text()
after = proof.read_text()
anchor = '    std.debug.print("SELECTED_WORKER actual scoped'
start = before.index(anchor)
end = before.index("\n}", start)
assert after.startswith(before[:start] + "    try writeRaw(parent, assigned, receipt);" + before[end:])
assert after[len(before[:start] + "    try writeRaw(parent, assigned, receipt);" + before[end:]):].startswith("\n// Proof-driver-only retained evidence.")
shutil.copyfile(proof, retained / "selected_worker_probe.zig")
wrapper = source / "apps/zxsh/src/selected_worker_root.zig"
assert not wrapper.exists() and not wrapper.is_symlink()
shutil.copyfile(driver / "selected_worker_root.zig", wrapper)
assert git(source, "hash-object", str(wrapper)) == selection["overlay_root_blob"]
assert sha(wrapper) == selection["overlay_root_sha256"]
shutil.copyfile(wrapper, retained / "selected_worker_root.zig")
for path, fixture in selection["fixtures"].items():
    destination = source / fixture["materialized"]
    assert not destination.exists() and not destination.is_symlink(), str(destination)
    shutil.copyfile(reference / path, destination)
    shutil.copyfile(destination, retained / destination.name)
    assert sha(destination) == fixture["sha256"]

expected_dirty = {
    " M apps/zxsh/build.zig",
    "?? apps/zxsh/src/selected_worker_probe.zig",
    "?? apps/zxsh/src/selected_worker_root.zig",
    "?? apps/zxsh/src/basic.xsh",
    "?? apps/zxsh/src/tooling-test.xsh",
}
# strip() would erase the leading status-space on the first row.
actual_dirty = subprocess.check_output(["git", "-C", str(source), "status", "--porcelain", "--untracked-files=all"], text=True).splitlines()
assert set(actual_dirty) == expected_dirty, actual_dirty
manifest_paths = sorted(set(selection["source_blobs"]) | {str(proof.relative_to(source)), str(wrapper.relative_to(source))} | {f["materialized"] for f in selection["fixtures"].values()})
manifest = {p: {"blob": git(source, "hash-object", p), "sha256": sha(source / p)} for p in manifest_paths}
(receipt / "source-manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")
(receipt / "source-status.expected").write_text("\n".join(sorted(expected_dirty)) + "\n")
(receipt / "source.actual").write_text(git(source, "rev-parse", "HEAD") + "\n")
(receipt / "tree.actual").write_text(git(source, "rev-parse", "HEAD^{tree}") + "\n")
(receipt / "reference.actual").write_text(git(reference, "rev-parse", "HEAD") + "\n")
(receipt / "preflight.status").write_text("authenticated\n")
