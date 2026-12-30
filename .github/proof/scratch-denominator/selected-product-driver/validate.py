"""Strict native unit admission; retain raw binary/logs even on red."""
import hashlib
import json
import os
import pathlib
import re
import shlex
import subprocess
import sys
from collections import Counter

phase = sys.argv[1]
assert phase in {"--pre-run", "--post-run"}

def real_no_symlinks(path):
    absolute = pathlib.Path(path).absolute()
    assert absolute.resolve(strict=True) == absolute, str(absolute)
    assert all(not p.is_symlink() for p in (absolute, *absolute.parents)), str(absolute)
    return absolute

source, receipt, compiler, cache_dir, prefix = map(real_no_symlinks, sys.argv[2:])
proof = real_no_symlinks(__file__).parent
selection_bytes = (proof / "selection.json").read_bytes()
assert (receipt / "selection.json").read_bytes() == selection_bytes

def unique_object(pairs):
    result = {}
    for key, value in pairs:
        assert key not in result, key
        result[key] = value
    return result

selection = json.loads(selection_bytes, object_pairs_hook=unique_object)
manifest = json.loads((receipt / "source-manifest.json").read_bytes(), object_pairs_hook=unique_object)
expected_blobs = dict(selection["source_blobs"])
expected_blobs["apps/zxsh/build.zig"] = selection["overlay_build_blob"]
expected_blobs["apps/zxsh/src/selected_worker_probe.zig"] = selection["overlay_probe_blob"]
expected_blobs["apps/zxsh/src/selected_worker_root.zig"] = selection["overlay_root_blob"]
for fixture in selection["fixtures"].values():
    expected_blobs[fixture["materialized"]] = fixture["blob"]
assert set(manifest) == set(expected_blobs)
for path, expected in manifest.items():
    assert set(expected) == {"blob", "sha256"} and expected["blob"] == expected_blobs[path], path

def sha(path):
    assert path.is_file() and not path.is_symlink(), str(path)
    return hashlib.sha256(path.read_bytes()).hexdigest()

def git(*args):
    return subprocess.check_output(["git", "-C", str(source), *args], text=True).strip()

# Always verify unchanged source after any native execution, even on red.
assert (receipt / "driver.actual").read_text() == (receipt / "driver.expected").read_text()
assert (receipt / "ref.expected").read_text().strip() == "refs/heads/proof/zxsh-selected-text-coverage-826c0f43"
expected_driver = {"app-build.zig", "selection.json", "prepare.py", "validate.py", "workflow.yml", "selected_worker_root.zig", "selected_worker_probe.zig", "validate_raw.py", "admit_retained.py", "run_product.py", "bpoz291-counted-child-replay.xsh"}
seen_driver = set()
for line in (receipt / "driver-files.sha256").read_text().splitlines():
    digest, name = line.split("  ", 1)
    assert name in expected_driver and name not in seen_driver
    assert sha(proof / name) == digest, name
    seen_driver.add(name)
assert seen_driver == expected_driver
assert (receipt / "workflow.active.blob").read_text().strip() == git("hash-object", str(proof / "workflow.yml"))
assert git("rev-parse", "HEAD") == selection["source"]
assert git("rev-parse", "HEAD^{tree}") == selection["tree"]
status = subprocess.check_output(["git", "-C", str(source), "status", "--porcelain", "--untracked-files=all"], text=True).splitlines()
assert sorted(status) == (receipt / "source-status.expected").read_text().splitlines()
for path, expected in manifest.items():
    assert git("hash-object", path) == expected["blob"] and sha(source / path) == expected["sha256"], path
assert sha(compiler) == selection["compiler"]
assert (receipt / "zig.version").read_text().strip() == "0.17.1"
assert (receipt / "build.status").read_text().strip() == "0"
assert (receipt / "build.tee.status").read_text().strip() == "0"
assert (receipt / "preflight.status").read_text().strip() == "authenticated"

binary = real_no_symlinks(receipt / "selected-worker-unit")
installed = real_no_symlinks(prefix / "bin/selected-worker-unit")
assert (receipt / "unit-binary.installed.path").read_text().strip() == str(installed)
assert (receipt / "unit-binary.installed.realpath").read_text().strip() == str(installed)
expected_hash = (receipt / "unit-binary.sha256").read_text().split()[0]
assert sha(binary) == expected_hash and sha(installed) == expected_hash
if phase == "--post-run":
    assert (receipt / "unit-binary.after.sha256").read_text().split()[0] == expected_hash
assert (receipt / "unit-binary.elf.status").read_text().strip() == "0"
abi = (receipt / "unit-binary.elf").read_text()
assert "Advanced Micro Devices X86-64" in abi and "ELF64" in abi
assert not re.search(r"\bINTERP\b|\(NEEDED\)", abi)

log = (receipt / "build.log").read_text()
commands = []
for line in log.splitlines():
    if not line.startswith("info(verbose): "):
        continue
    row = shlex.split(line.removeprefix("info(verbose): "))
    if len(row) > 1 and row[1] == "test":
        commands.append(row)
assert len(commands) == 1, len(commands)
argv = commands[0]
assert pathlib.Path(argv[0]).resolve() == compiler
assert "-Mroot=src/selected_worker_root.zig" in argv and "-Osafe" in argv and "-target" in argv
assert argv[argv.index("-target") + 1] == "x86_64-linux-musl"
filters = [argv[i + 1] for i, arg in enumerate(argv) if arg == "--test-filter"]
assert filters == selection["filters"], filters
assert not any(arg.startswith("-Mtest_paths=") or arg == "test_paths" for arg in argv)
# Exact single install graph: proof test and precisely the three product roots.
expected_products = {"src/main.zig": "zxsh", "src/main_xsht.zig": "zxsht", "src/test_helper.zig": "xsh-test-helper"}
product_commands = {}
for line in log.splitlines():
    if not line.startswith("info(verbose): "):
        continue
    row = shlex.split(line.removeprefix("info(verbose): "))
    if len(row) < 2 or row[1] != "build-exe":
        continue
    roots = [arg.removeprefix("-Mroot=") for arg in row if arg.startswith("-Mroot=")]
    if not roots or roots[0] not in expected_products:
        continue
    root = roots[0]
    assert root not in product_commands
    assert pathlib.Path(row[0]).resolve() == compiler and "-Osafe" in row
    assert row[row.index("-target") + 1] == "x86_64-linux-musl"
    assert row[row.index("--name") + 1] == expected_products[root]
    if root != "src/test_helper.zig":
        assert [arg for arg in row if arg.startswith("-Mzxsh_options=")] == [arg for arg in argv if arg.startswith("-Mzxsh_options=")]
    product_commands[root] = row
assert set(product_commands) == set(expected_products)
product_manifest = json.loads((receipt / "product-manifest.json").read_bytes(), object_pairs_hook=unique_object)
assert set(product_manifest) == set(expected_products.values())
for name, identity in product_manifest.items():
    assert set(identity) == {"sha256", "size"}
    actual = real_no_symlinks(prefix / "bin" / name)
    retained = real_no_symlinks(receipt / "products" / name)
    assert sha(actual) == sha(retained) == identity["sha256"]
    assert actual.stat().st_size == retained.stat().st_size == identity["size"]
    assert (receipt / (name + ".elf.status")).read_text().strip() == "0"
    abi_product = (receipt / (name + ".elf")).read_text()
    assert "Advanced Micro Devices X86-64" in abi_product and "ELF64" in abi_product
    assert not re.search(r"\bINTERP\b|\(NEEDED\)", abi_product)
    if name in {"zxsh", "zxsht"}:
        # Existing zxsh_native.require_musl startup-symbol rule, on exact
        # retained binary, before either proof runner or native fixture.
        startup = set(subprocess.check_output(["nm", "-j", str(retained)], text=True).splitlines())
        assert "__init_libc" in startup and "__libc_start_main_impl" not in startup

# No test run inside the build graph: retained binary will be executed once.
assert not re.search(r"\brun test\b", log)
options_arg = [arg.removeprefix("-Mzxsh_options=") for arg in argv if arg.startswith("-Mzxsh_options=")]
assert len(options_arg) == 1
raw_options = pathlib.Path(options_arg[0])
if not raw_options.is_absolute():
    raw_options = source / "apps/zxsh" / raw_options
assert raw_options.is_file() and not raw_options.is_symlink()
options = real_no_symlinks(raw_options)
assert options.is_relative_to(cache_dir)
options_text = options.read_text()
assert "pub const native_tests: bool = true;" in options_text
assert re.search(r'pub const source_revision: .*"' + selection["source"] + r'";', options_text)
# Verify actual defined native test-function symbols before execution, not
# merely the filtered argv or eventual log. Reject any extra symbol/test.
expected_symbols = selection["named"] + selection["anonymous"]
assert len(expected_symbols) == len(set(expected_symbols)) == 8
symbols_raw = subprocess.check_output(["nm", "-a", "--defined-only", str(binary)], text=True)
symbols = []
for line in symbols_raw.splitlines():
    match = re.fullmatch(r"[0-9a-fA-F]+\s+[tT]\s+(.+)", line)
    if match and re.search(r"\.test(?:\.|_[0-9]+(?:$|\.))", match[1]):
        symbols.append(match[1])
if phase == "--pre-run":
    # Keep actual defined symbols even if identity admission fails.
    (receipt / "unit-symbols.raw").write_text(symbols_raw)
    (receipt / "unit-symbols.actual").write_text("\n".join(sorted(symbols)) + "\n")
assert Counter(symbols) == Counter(expected_symbols), symbols
admission = {
    "compiler": selection["compiler"], "source": selection["source"],
    "tree": selection["tree"], "binary": expected_hash, "filters": filters,
    "defined_test_symbols": sorted(symbols), "only_unit_artifact": False, "product_commands": product_commands, "products": product_manifest,
    "installed_realpath": str(installed), "retained_realpath": str(binary),
}
if phase == "--pre-run":
    assert (receipt / "direct.status").read_text().strip() == "not-run"
    assert not (receipt / "direct.log").exists()
    assert not (receipt / "selected-worker-raw.receipt").exists()
    (receipt / "build-options.zig").write_bytes(options.read_bytes())
    (receipt / "compiler.argv.json").write_text(json.dumps(argv, indent=2) + "\n")
    (receipt / "unit-build-admission.json").write_text(json.dumps(admission, indent=2) + "\n")
    (receipt / "pre-run.status").write_text("admitted\n")
    sys.exit(0)
assert (receipt / "pre-run.status").read_text().strip() == "admitted"
assert json.loads((receipt / "unit-build-admission.json").read_text()) == admission
assert (receipt / "unit-symbols.raw").read_text() == symbols_raw
assert (receipt / "build-options.zig").read_bytes() == options.read_bytes()
assert json.loads((receipt / "compiler.argv.json").read_text()) == argv

# Any real unit failure remains red; no unexplained anonymous test is accepted.
assert (receipt / "direct.status").read_text().strip() == "0"
assert (receipt / "direct.tee.status").read_text().strip() == "0"
out = (receipt / "direct.log").read_text()
expected = selection["named"] + selection["anonymous"]
def exact_outcomes(text, names):
    rows = re.findall(r"^(\d+)/(\d+) (.*)\.\.\.OK$", text, re.M)
    assert len(rows) == len(names), rows
    assert [int(row[0]) for row in rows] == list(range(1, len(names) + 1))
    assert all(int(row[1]) == len(names) for row in rows)
    assert Counter(row[2] for row in rows) == Counter(names), rows
    assert text.splitlines().count(f"All {len(names)} tests passed.") == 1
    assert not re.search(r"^\d+/\d+ .*\.\.\.(?:FAIL|SKIP)", text, re.M)

exact_outcomes(out, expected)
work = real_no_symlinks((receipt / "direct-work-root").read_text().strip())
assert work == pathlib.Path(os.environ["RUNNER_TEMP"]) / "selected-worker-native"
assert work.is_dir() and work.stat().st_uid == os.getuid() and work.stat().st_mode & 0o777 == 0o700
subprocess.run([sys.executable, "-I", "-B", str(proof / "validate_raw.py"), str(receipt), str(source)], check=True)
(receipt / "unit.status").write_text("actual actual selected worker thread/socket native units and complete dispatch receipt passed; external process proof separate\n")
