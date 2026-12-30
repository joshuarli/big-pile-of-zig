"""Verify one actual app test-focused graph; never run the test binary again."""
import hashlib
import json
from pathlib import Path
import re
import shlex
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
    require((evidence / "unit.status").read_text() == "0\n", "actual graph did not return zero")
    log = (evidence / "unit.log").read_text()
    commands = [shlex.split(line.split("info(verbose): ", 1)[1])
                for line in log.splitlines() if "info(verbose): " in line]
    compile_commands = [argv for argv in commands if len(argv) > 2 and argv[1] == "test"
                        and "-Mroot=src/tests.zig" in argv]
    require(len(compile_commands) == 1, "not exactly one emitted app test compile")
    compiler = compile_commands[0]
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
    working = src / "apps/zxsh"
    def absolute(value):
        path = Path(value)
        return path.resolve() if path.is_absolute() else (working / path).resolve()
    option_path = absolute(options[0])
    option_text = option_path.read_text()
    helper = re.search(r'pub const xsh_test_helper: [^=]+ = "([^"]+)";', option_text)
    require(helper is not None, "generated helper path missing")
    helper_path = absolute(helper.group(1))
    require(helper_path.is_file() and helper_path.name == "xsh-test-helper",
            "unit is not using generated exact helper")
    run_commands = [argv for argv in commands if argv and Path(argv[0]).name == "test"
                    and "--listen=-" in argv]
    require(len(run_commands) == 1, "expected one actual Zig test protocol execution")
    run_argv = run_commands[0]
    binary = absolute(run_argv[0])
    require(binary.is_file(), "emitted test binary missing after execution")
    binary_bytes = binary.read_bytes()
    require(f"tests.test.{FILTER}".encode() in binary_bytes or FILTER.encode() in binary_bytes,
            "named unit is absent from emitted binary")
    summary = re.findall(r"run test (\d+) pass \((\d+) total\)", log)
    require(summary and all(p == t and int(p) > 0 for p, t in summary),
            "missing or nonzero-failure test summary")
    require(re.search(r"run test [0-9]+ pass, [0-9]+ fail", log) is None,
            "reported failure in actual graph")
    (evidence / "unit.elf").write_text(static_amd64(binary))
    (evidence / "helper.elf").write_text(static_amd64(helper_path))
    (evidence / "generated-test-paths.zig").write_text(option_text)
    result = {"source": SOURCE, "tree": TREE, "tests_blob": TESTS,
              "filter": FILTER, "actual_compiler_filter": FILTER,
              "compiler_command": compiler, "actual_test_command": run_argv,
              "actual_test_executions": 1, "binary_bytes": binary.stat().st_size,
              "binary_sha256": sha(binary), "helper_bytes": helper_path.stat().st_size,
              "helper_sha256": sha(helper_path), "summary": summary,
              "raw_log_sha256": sha(evidence / "unit.log"),
              "scope": "one app focused unit graph; no independent replay or full archive"}
    (evidence / "unit-admission.json").write_text(json.dumps(result, indent=2) + "\n")
    print(json.dumps({"filter": FILTER, "summary": summary,
                      "binary_sha256": result["binary_sha256"],
                      "helper_sha256": result["helper_sha256"],
                      "actual_test_executions": 1}))

if __name__ == "__main__":
    main()
