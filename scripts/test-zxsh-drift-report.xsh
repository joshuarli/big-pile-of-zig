#!/usr/bin/env xsh
##! Frozen schema-1 output from the Python drift fixture, with dynamic paths.

type SourceRow = {kind: Str, status: Str, path: Str}

proc check() {
  assert args.len() == 7, "expected report, revisions, paths, triple and control"
  let report = fp"{args[0]}"
  let base = args[1]
  let head = args[2]
  let left = args[3]
  let right = args[4]
  let triple = args[5]
  let changed: List[Str] = if args[6] == "matching" { [] } else { ["common"] }
  let none: List[Str] = []
  let rows: List[SourceRow] = []
  let expected = {
    api: {added: none, base: 1, changed: none, head: 1, removed: none},
    base: {revision: base, worktree: left, xsht: f"{left}/target/{triple}/verification/xsht"},
    commits: {ahead: 1, linear: true},
    foundation_replay: null,
    head: {revision: head, worktree: right, xsht: f"{right}/target/{triple}/verification/xsht"},
    native_tests: {added: none, base: 0, head: 0, removed: none},
    schema: 1,
    semantic_sources_changed: none,
    source_xsh: {added: 0, base: 0, changes: rows, head: 0, modified: 0, removed: 0, renamed: 0},
    xsht: {commands_added: none, commands_removed: none, help_changed: changed},
  }
  let want = json.encode(expected, ensure_ascii: true)? + "\n"
  let got = report.read_text()?
  assert got == want, f"drift output differs from frozen Python result: {got}"
  Ok(())
}
match check() {
  Ok(_) => exit 0
  Err(failure) => { eprint $failure.message; exit 1 }
}
