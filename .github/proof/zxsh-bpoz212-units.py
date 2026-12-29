"""Authenticate the actual CLI-focused compiler argv and replayed unit names."""
import hashlib
import json
import os
from pathlib import Path
import re
import shlex
import subprocess
import sys

FILTER = "cli "
ROOT_TESTS = {
    "cli usage names a value as its parameter is written",
    "cli options take an underscore for a dash",
    "cli words that lead nowhere run the last entry they passed",
}
ZIG_SHA = "54e29a48fdfb0bc37d4252742b8a9d21112e9f7a1e578236dd321a022e6a5a35"
DECL = re.compile(r'^[ \t]*test[ \t]+"([^"\\]*(?:\\.[^"\\]*)*)"[ \t]*\{', re.M)
ANON = re.compile(r'^[ \t]*test[ \t]*\{', re.M)
OUTCOME = re.compile(r"^(\d+)/(\d+) (.+?)\.{3}(OK|SKIP|FAIL(?:.*))$", re.M)

def require(condition, detail):
    if not condition:
        raise ValueError(detail)

def digest(path):
    with path.open("rb") as f:
        return hashlib.file_digest(f, "sha256").hexdigest()

def below(path, parent):
    return path == parent or parent in path.parents

def prepare(checkout, evidence):
    cwd = checkout / "apps/zxsh"
    root = cwd / "src/tests.zig"
    log = (evidence / "cli-unit-focus.log").read_text()
    commands = []
    for line in log.splitlines():
        if line.startswith("info(verbose): "):
            argv = shlex.split(line.removeprefix("info(verbose): "))
            if argv and Path(argv[0]).name == "zig" and len(argv) > 1 and argv[1] == "test":
                commands.append((line, argv))
    require(len(commands) == 1, "missing or repeated actual Zig test compiler argv")
    line, compiler = commands[0]
    zig = (cwd / compiler[0]).resolve()
    require(zig.is_file() and digest(zig) == ZIG_SHA, "untrusted unit compiler")
    filters = [compiler[i + 1] for i, arg in enumerate(compiler[:-1]) if arg == "--test-filter"]
    require(filters == [FILTER], "actual compiler filter differs from the intended single filter")
    module_paths = {}
    for arg in compiler[2:]:
        if arg.startswith("-M") and "=" in arg:
            name, path = arg[2:].split("=", 1)
            module_paths[name] = (cwd / path).resolve()
    require(module_paths.get("root") == root, "wrong actual test root")
    (evidence / "cli-unit-compiler-argv").write_text(line + "\n")
    summaries = re.findall(r'^Build Summary: [^\n]*?([0-9]+)/([0-9]+) tests passed', log, re.M)
    require(len(summaries) == 1, "missing or duplicate actual test count")
    passed, total = map(int, summaries[0])
    require(passed == total and total >= len(ROOT_TESTS), "failed or empty unit selection")
    runners = []
    for line in log.splitlines():
        if not line.startswith("info(verbose): "):
            continue
        argv = shlex.split(line.removeprefix("info(verbose): "))
        if argv and Path(argv[0]).name == "test" and argv[-1:] == ["--listen=-"]:
            runners.append((line, argv))
    require(len(runners) == 1, "expected exactly one emitted native test runner")
    runner_line, runner = runners[0]
    require(len(runner) == 4 and runner[1].startswith("--cache-dir=") and
            re.fullmatch(r"--seed=(?:0x)?[0-9a-fA-F]+", runner[2]) is not None,
            "unexpected actual runner argv")
    exe = (cwd / runner[0]).resolve()
    cache = (cwd / runner[1].removeprefix("--cache-dir=")).resolve()
    disposable = checkout.parent
    require(below(exe, disposable) and below(cache, disposable) and exe.is_file() and
            bool(re.search(r"/o/[0-9a-fA-F]+/test$", exe.as_posix())) and
            exe.stat().st_mode & 0o111, "runner escaped the disposable build cache")
    require(all("\n" not in arg and "\r" not in arg for arg in (str(exe), runner[1], runner[2])),
            "unexpected control characters in test runner argv")
    (evidence / "cli-unit-replay.argv").write_text("\n".join([str(exe), *runner[1:3]]) + "\n")
    (evidence / "cli-unit-runner-argv").write_text(runner_line + "\n")
    admission = {
        "filter": FILTER,
        "compiler_argv": compiler,
        "compiler": str(zig),
        "compiler_sha256": digest(zig),
        "root": str(root),
        "root_sha256": digest(root),
        "modules": {name: str(path) for name, path in module_paths.items()},
        "runner": [str(exe), *runner[1:3]],
        "runner_sha256": digest(exe),
        "build_selected": total,
        "build_passed": passed,
    }
    (evidence / "cli-unit-admission.json").write_text(json.dumps(admission, indent=2) + "\n")

def source_declarations(path):
    text = path.read_text(encoding="utf-8", errors="strict")
    named = [(m.group(1), text.count("\n", 0, m.start()) + 1) for m in DECL.finditer(text)]
    anonymous = [text.count("\n", 0, m.start()) + 1 for m in ANON.finditer(text)]
    return named, anonymous

def verify(checkout, evidence):
    admission = json.loads((evidence / "cli-unit-admission.json").read_text())
    exe = Path(admission["runner"][0])
    require(digest(exe) == admission["runner_sha256"], "unit binary changed during replay")
    log = (evidence / "cli-unit-replay.log").read_text()
    summaries = re.findall(r'^All ([0-9]+) tests passed\.$', log, re.M)
    require(len(summaries) == 1, "missing or duplicate actual direct count")
    total = int(summaries[0])
    require(total == admission["build_selected"] == admission["build_passed"], "direct and build counts differ")
    outcomes = [m.groups() for m in OUTCOME.finditer(log)]
    require(len(outcomes) == total, "unaccounted actual unit results")
    require([int(m[0]) for m in outcomes] == list(range(1, total + 1)) and
            all(int(m[1]) == total and m[3] == "OK" for m in outcomes),
            "invalid order, skip or failure in actual outcomes")
    require(len({m[2] for m in outcomes}) == total, "duplicate actual unit names")
    root = Path(admission["root"])
    require(digest(root) == admission["root_sha256"], "test source changed")
    # The selected root declarations are exact. Imported tests are
    # discovered from the actual filtered runner, not an assumed count.
    root_named, _ = source_declarations(root)
    root_expected = {name for name, _ in root_named if FILTER in name}
    require(ROOT_TESTS <= root_expected, "recovered root CLI tests missing")
    require(any(name == "eval.test.cli status preserves failed launch identity across allocation failure and transfer"
                for _, _, name, _ in outcomes), "new exact allocation-failure/transfer unit did not execute")
    actual_root = {name.split(".test.", 1)[1] for _, _, name, _ in outcomes
                   if name.startswith("tests.test.")}
    require(actual_root == root_expected, "actual root CLI selection incomplete or contains non-filtered names")
    modules = {name: Path(path) for name, path in admission["modules"].items()}
    tracked = subprocess.check_output(["git", "-c", f"safe.directory={checkout}", "-C",
                                       str(checkout), "ls-files", "-z", "--", "*.zig"])
    files = [checkout / os.fsdecode(name) for name in tracked.split(b"\0") if name]
    # The compiler itself is authenticated above. In the unlikely event a
    # filtered dependency test comes from its stdlib, admit only that exact
    # pinned source, not an arbitrary host installation.
    lib = Path(admission["compiler"]).resolve().parent.parent / "lib/zig"
    file_cache = {}
    def declared(path):
        if path not in file_cache:
            file_cache[path] = source_declarations(path)
        return file_cache[path]
    def candidates(prefix):
        leaf = prefix.rsplit(".", 1)[-1]
        explicit = modules.get(prefix)
        if prefix == "tests":
            return [root]
        if explicit is not None and explicit.is_file() and explicit.suffix == ".zig":
            return [explicit]
        # Keep all tracked matching source stems; use actual declaration
        # and exact package/module identity to resolve a unique source.
        choices = [path for path in files if path.stem == leaf]
        if lib.is_dir():
            choices.extend(path for path in lib.rglob(leaf + ".zig") if path.is_file())
        return sorted(set(choices))
    def location(path, lines):
        require(path.is_file() and (below(path, checkout) or below(path, lib)), "source escaped pinned trees")
        return {"source": str(path.relative_to(checkout)) if below(path, checkout) else
                "pinned-zig-lib/" + str(path.relative_to(lib)),
                "source_sha256": digest(path), "declaration_lines": lines}
    result = []
    anon = {}
    for number, _, name, _ in outcomes:
        if ".test." in name:
            prefix, label = name.split(".test.", 1)
            require(FILTER in label, f"actual named unit does not match filter: {name}")
            choices = [(path, line) for path in candidates(prefix)
                       for declared_name, line in declared(path)[0] if declared_name == label]
            require(len(choices) == 1, f"unresolved/ambiguous actual named declaration: {name}: {choices}")
            path, line = choices[0]
            result.append({"ordinal": int(number), "name": name, "kind": "named",
                           "source": location(path, [line])})
        else:
            match = re.fullmatch(r"(.+)\.test_[0-9]+", name)
            require(match is not None, f"unrecognized actual unnamed test: {name}")
            anon.setdefault(match[1], []).append((int(number), name))
    for prefix, members in anon.items():
        choices = [(path, declared(path)[1]) for path in candidates(prefix) if declared(path)[1]]
        # Source modules may have multiple indistinguishable anonymous
        # declarations; bind the verified group without inventing names.
        require(len(choices) == 1 and len(choices[0][1]) == len(members),
                f"unresolved anonymous group {prefix}: {choices}, {members}")
        path, lines = choices[0]
        for number, name in members:
            result.append({"ordinal": number, "name": name, "kind": "anonymous",
                           "source": location(path, lines)})
    require(len(result) == total, "not every actual outcome has an exact source declaration")
    result.sort(key=lambda row: row["ordinal"])
    receipt = {**admission, "direct_selected": total, "direct_passed": total,
               "direct_failed": 0, "direct_skipped": 0,
               "root_named": sorted(root_expected),
               "imported_named": [row for row in result if row["kind"] == "named" and
                                  not row["name"].startswith("tests.test.")],
               "anonymous": [row for row in result if row["kind"] == "anonymous"],
               "all_outcomes": result}
    (evidence / "cli-unit-replay.json").write_text(json.dumps(receipt, indent=2) + "\n")
    print("CLI unit proof:", total, "actual passes;", len(root_expected), "root named;",
          len(receipt["imported_named"]), "imported named;", len(receipt["anonymous"]), "anonymous")

if __name__ == "__main__":
    phase, checkout, evidence = sys.argv[1:]
    checkout, evidence = Path(checkout).resolve(), Path(evidence).resolve()
    if phase == "prepare":
        prepare(checkout, evidence)
    elif phase == "verify":
        verify(checkout, evidence)
    else:
        raise ValueError("invalid proof phase")
