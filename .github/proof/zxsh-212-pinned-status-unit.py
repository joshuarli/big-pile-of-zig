"""Verify one actual app test-focused graph; never run the test binary again."""
import hashlib
import json
from pathlib import Path
import re
import shlex
import shutil
import subprocess
import sys
import os

FILTER = "process plans preserve argv, environment, streams, and exit status"
SOURCE = "6658d2f9d2384dc03c78796000cd37fecef5ead4"
TREE = "1eed10b16dc15b8e25201d6faeea6d81782d58b1"
TESTS = "f71d2cd4da40a581cd345c3a3eb4cf3e936cd1c9"
COMPILER = "54e29a48fdfb0bc37d4252742b8a9d21112e9f7a1e578236dd321a022e6a5a35"

def require(condition, message):
    if not condition:
        raise ValueError(message)

def sha(path):
    with path.open("rb") as file:
        return hashlib.file_digest(file, "sha256").hexdigest()

def static_amd64(path):
    output = subprocess.check_output(["readelf", "-h", "-l", "-d", str(path)], text=True,
                                     env={**os.environ, "LC_ALL": "C"})
    require("Advanced Micro Devices X86-64" in output and
            not any(line.strip().startswith("INTERP ") or "(NEEDED)" in line
                    for line in output.splitlines()), f"not static AMD64: {path.name}")
    return output

def main():
    require(len(sys.argv) == 3, "usage: verifier <exact-source-checkout> <evidence>")
    src, evidence = (Path(arg).resolve() for arg in sys.argv[1:])
    graph_status = int((evidence / "unit.status").read_text().strip())
    log = (evidence / "unit.log").read_text()
    commands = [shlex.split(line.split("info(verbose): ", 1)[1])
                for line in log.splitlines() if "info(verbose): " in line]
    compile_commands = [argv for argv in commands if len(argv) > 2 and argv[1] == "test"
                        and "-Mroot=src/tests.zig" in argv]
    require(len(compile_commands) == 1, "not exactly one emitted app test compile")
    compiler = compile_commands[0]
    working = src / "apps/zxsh"
    roots = [arg.split("=", 1)[1] for arg in compiler if arg.startswith("-Mroot=")]
    require(len(roots) == 1 and (working / roots[0]).resolve() == src / "apps/zxsh/src/tests.zig",
            "actual test compiler root is not the exact application tests.zig")
    require(compiler.count("--test-filter") == 1 and
            compiler[compiler.index("--test-filter") + 1] == FILTER,
            "actual Zig compiler filter differs")
    require("-Osafe" in compiler and "-target" in compiler
            and compiler[compiler.index("-target") + 1] == "x86_64-linux-musl",
            "actual native target/profile differs")
    require(sha(Path(compiler[0])) == COMPILER, "emitted compiler differs")
    require((src / "apps/zxsh/src/tests.zig").read_text().count(f'test "{FILTER}" {{') == 1,
            "named unit source is absent or duplicated")
    options = [arg.split("=", 1)[1] for arg in compiler if arg.startswith("-Mtest_paths=")]
    require(len(options) == 1, "missing authentic test_paths options")
    cache = evidence.parent / "cache"
    require(cache.is_dir() and not cache.is_symlink() and cache.resolve() == cache,
            "proof cache is not the exact ordinary directory")
    def absolute(value):
        path = Path(value)
        lexical = Path(os.path.abspath(path if path.is_absolute() else working / path))
        resolved = lexical.resolve(strict=True)
        require(resolved == lexical and not lexical.is_symlink() and resolved.is_relative_to(cache),
                "generated file is a symlink or outside the admitted proof cache")
        require(resolved.is_file(), "generated file is not a regular file")
        return resolved
    option_path = absolute(options[0])
    option_text = option_path.read_text()
    build_options = [arg.split("=", 1)[1] for arg in compiler if arg.startswith("-Mzxsh_options=")]
    require(len(build_options) == 1, "missing actual zxsh build options")
    build_options_text = absolute(build_options[0]).read_text()
    require("pub const native_tests: bool = true;" in build_options_text and SOURCE in build_options_text,
            "actual build options do not bind native test mode and exact source revision")
    (evidence / "generated-test-paths.zig").write_text(option_text)
    (evidence / "generated-zxsh-options.zig").write_text(build_options_text)

    # The graph is authenticated; retain trusted emitted bytes before any
    # final status, symbol-inventory or denominator decision. Failures in
    # one independent admission do not erase a successful other export.
    product_dir = evidence.parent / "products"
    products = {}
    product_error = None
    try:
        product_paths = {}
        for option_name, binary_name in (("zxsh", "zxsh"), ("zxsht", "zxsht"),
                                         ("xsh_test_helper", "xsh-test-helper")):
            matches = re.findall(r'pub const ' + option_name + r': [^=]+ = "([^"]+)";', option_text)
            require(len(matches) == 1, f"generated {option_name} path missing or duplicated")
            path = absolute(matches[0])
            require(path.name == binary_name, f"unit graph did not emit its actual {binary_name}")
            product_paths[binary_name] = path
        require(len(set(product_paths.values())) == 3, "generated products alias one another")
        require(not product_dir.exists() and not product_dir.is_symlink(), "refusing an existing product export")
        partial = evidence.parent / "products.partial"
        require(not partial.exists() and not partial.is_symlink(), "refusing an existing partial product export")
        partial.mkdir()
        for name, path in product_paths.items():
            headers = static_amd64(path)
            if name != "xsh-test-helper":
                symbols = set(subprocess.check_output(["nm", "-j", str(path)], text=True).splitlines())
                require("__init_libc" in symbols and "__libc_start_main_impl" not in symbols,
                        f"non-musl startup symbols: {name}")
            dest = partial / name
            shutil.copy2(path, dest)
            require(dest.stat().st_size == path.stat().st_size and sha(dest) == sha(path),
                    f"copied product bytes changed: {name}")
            (partial / f"{name}.elf").write_text(headers)
            products[name] = {"bytes": dest.stat().st_size, "sha256": sha(dest)}
        (partial / "products.sha256").write_text("".join(
            f"{products[name]['sha256']}  {name}\n" for name in ("zxsh", "zxsht", "xsh-test-helper")))
        manifest = {"revision": SOURCE, "tree": TREE, "reference": "b29303014216eda9e3ec3625f37d1b89d9003c34",
                    "target": "x86_64-linux-musl", "optimize": "ReleaseSafe", "native_tests": True,
                    "products": products, "origin": "actual emitted test-focused graph prerequisites",
                    "state": "not release or native qualification", "raw_graph_status": graph_status}
        (partial / "product.json").write_text(json.dumps(manifest, indent=2) + "\n")
        partial.rename(product_dir)
    except (ValueError, OSError, subprocess.CalledProcessError) as error:
        product_error = str(error)
    if product_error is not None and products:
        # Retain only already verified individual files as explicitly partial
        # evidence, not the complete-triplet artifact. A partial retention
        # problem must not prevent independent unit admission.
        try:
            partial_evidence = evidence / "partial-products"
            partial_evidence.mkdir()
            for name, admitted in products.items():
                original = partial / name
                require(original.is_file() and sha(original) == admitted["sha256"],
                        f"already admitted partial product changed: {name}")
                shutil.copy2(original, partial_evidence / name)
                shutil.copy2(partial / f"{name}.elf", partial_evidence / f"{name}.elf")
        except (ValueError, OSError) as error:
            product_error += f"; partial retention failed: {error}"
    (evidence / "product-retention.json").write_text(json.dumps({
        "state": "admitted" if product_error is None else "refused",
        "reason": product_error, "source": SOURCE, "tree": TREE,
        "actual_verified_products": products, "raw_graph_status": graph_status,
        "product_manifest_sha256": sha(product_dir / "product.json") if product_error is None else None
    }, indent=2) + "\n")

    run_commands = [argv for argv in commands if argv and Path(argv[0]).name == "test"
                    and "--listen=-" in argv]
    binary = None
    run_argv = None
    unit_error = None
    unit_export = evidence / "unit-test-binary"
    try:
        require(len(run_commands) == 1, "expected one actual Zig test protocol execution")
        run_argv = run_commands[0]
        binary = absolute(run_argv[0])
        (evidence / "unit.elf").write_text(static_amd64(binary))
        require(not unit_export.exists() and not unit_export.is_symlink(), "refusing an existing unit export")
        shutil.copy2(binary, unit_export)
        require(unit_export.stat().st_size == binary.stat().st_size and sha(unit_export) == sha(binary),
                "copied unit bytes changed")
    except (ValueError, OSError, subprocess.CalledProcessError) as error:
        unit_error = str(error)
    (evidence / "unit-retention.json").write_text(json.dumps({
        "state": "admitted" if unit_error is None else "refused",
        "reason": unit_error, "source": SOURCE, "tree": TREE, "raw_graph_status": graph_status,
        "actual_test_command": run_argv,
        "binary_bytes": unit_export.stat().st_size if unit_error is None else None,
        "binary_sha256": sha(unit_export) if unit_error is None else None
    }, indent=2) + "\n")

    # The final verdict remains strict. Even if a later symbol/summary
    # verifier rejects, the admitted unit and/or product triplet survive.
    selected = []
    summary = re.findall(r"run test (\d+) pass \((\d+) total\)", log)
    verdict_error = None
    try:
        require(unit_error is None, f"unit binary admission refused: {unit_error}")
        named = f"tests.test.{FILTER}"
        symbols = subprocess.check_output(["nm", "-j", str(unit_export)], text=True).splitlines()
        selected = sorted({symbol for symbol in symbols
                           if re.fullmatch(r"[A-Za-z0-9_.$]+\.test(?:_[0-9]+|\..+)", symbol)})
        (evidence / "actual-test-selection.txt").write_text("\n".join(selected) + "\n")
        allowed = {named, "tests.test_0", "zxsh.test_0"}
        require(named in selected and set(selected) <= allowed and named.encode() in unit_export.read_bytes(),
                f"unexpected actual focused test symbols: {selected}")
        require(graph_status == 0, "actual graph did not return zero")
        require(summary and all(int(p) == int(t) == len(selected) for p, t in summary),
                f"actual run denominator differs from emitted test symbols: {summary}")
        require(re.search(r"run test [0-9]+ pass, [0-9]+ fail", log) is None,
                "reported failure in actual graph")
        require(product_error is None, f"actual prerequisite products refused: {product_error}")
    except (ValueError, OSError, subprocess.CalledProcessError) as error:
        verdict_error = str(error)
    result = {"source": SOURCE, "tree": TREE, "tests_blob": TESTS,
              "filter": FILTER, "actual_compiler_filter": FILTER,
              "compiler_command": compiler, "actual_test_command": run_argv,
              "actual_test_executions": len(run_commands), "actual_test_symbols": selected,
              "actual_test_count": len(selected), "raw_graph_status": graph_status,
              "unit_retention": "admitted" if unit_error is None else "refused",
              "product_retention": "admitted" if product_error is None else "refused",
              "binary_bytes": unit_export.stat().st_size if unit_error is None else None,
              "binary_sha256": sha(unit_export) if unit_error is None else None,
              "helper_bytes": products.get("xsh-test-helper", {}).get("bytes"),
              "helper_sha256": products.get("xsh-test-helper", {}).get("sha256"),
              "summary": summary, "products": products,
              "product_manifest_sha256": sha(product_dir / "product.json") if product_error is None else None,
              "raw_log_sha256": sha(evidence / "unit.log"),
              "verdict": "pass" if verdict_error is None else "refused",
              "reason": verdict_error, "scope": "one app focused unit graph; no independent replay or full archive"}
    (evidence / "unit-admission.json").write_text(json.dumps(result, indent=2) + "\n")
    print(json.dumps({"filter": FILTER, "summary": summary, "verdict": result["verdict"],
                      "binary_sha256": result["binary_sha256"], "products": products,
                      "actual_test_executions": len(run_commands), "reason": verdict_error}))
    require(verdict_error is None, verdict_error)

if __name__ == "__main__":
    main()
