#!/usr/bin/env xsh
##! Offline controls for the drift CLI, using a disposable local Git history.

type Harness = {runtime: Str, script: Str, repo: Str}

proc run_case(harness: Harness, arguments: List[Str], status: Int, fragment: Str, err = false) {
  let argv = [harness.runtime, harness.script, @arguments]
  let result = process.capture(process.command_argv(harness.runtime, argv, env: {XSH_REPO: harness.repo}, timeout: 10s))?
  assert result.status.exited_with(status), f"wrong status for {arguments.join(separator: " ")}: {result.status.shell_code()?}"
  let stdout = result.stdout as Str
  let stderr = result.stderr as Str
  assert fragment in (if err { stderr } else { stdout }), f"missing {fragment}: stdout={stdout} stderr={stderr}"
  if err { assert stdout == "", "unexpected partial stdout" }
  Ok(())
}
proc integration() {
  let tmp = fs.tempdir()?
  defer { tmp.close() }
  let repo = tmp.host_path()?
  let init = process.run(process.command_argv("git", ["git", "init", "-q"], cwd: repo))?
  assert init.exited_with(0), "git init failed"
  var history = ""
  for i in range(251) {
    history += f"commit refs/heads/upstream\ncommitter Test <test@example.org> {1000000000 + i} +0000\ndata 1\nx\n\n"
  }
  let imported = process.run(process.command_argv("git", ["git", "fast-import", "--quiet"], cwd: repo, stdin: bytes.from_text(history)))?
  assert imported.exited_with(0), "git fast-import failed"
  let helper = process.script_path()?.resolve()?.parent() / "zxsh-drift.xsh"
  let runtime = applet.current_exe()?.resolve()?
  let harness = Harness(runtime: runtime.display(), script: helper.display(), repo: repo.display())
  run_case(harness, ["--check-distance", "--base", "upstream", "--head", "upstream"], 0, " 0 commits")
  run_case(harness, ["--check-distance", "--base", "upstream~249", "--head", "upstream"], 0, " 249 commits")
  # Threshold errors intentionally retain the distance line on stdout.
  let threshold = process.capture(process.command_argv(harness.runtime, [harness.runtime, harness.script, "--check-distance", "--base", "upstream~250", "--head", "upstream"], env: {XSH_REPO: harness.repo}, timeout: 10s))?
  assert threshold.status.exited_with(1), "250 commits accepted"
  assert " 250 commits" in threshold.stdout as Str and "review threshold reached" in threshold.stderr as Str, "threshold evidence missing"
  run_case(harness, ["--check-distance", "--base", "upstream", "--head", "upstream~1"], 1, "not an ancestor", err: true)
  run_case(harness, ["--check-distance", "--base", "missing", "--head", "upstream"], 1, "not a commit", err: true)
  run_case(harness, ["--check-distance", "--json"], 2, "zxsh-drift.xsh: error: --check-distance cannot be combined", err: true)
  run_case(harness, ["--base", "upstream", "--head", "upstream"], 1, "same revision", err: true)
  run_case(harness, ["--base", "upstream~1", "--head", "upstream"], 1, "missing exact oracle worktree", err: true)
  print "test-zxsh-drift: 8 local CLI controls passed"
  Ok(())
}

proc signal_case(signal: Str, number: Int) {
  let temp = fs.tempdir()?
  defer { temp.close() }
  let dir = temp.host_path()?
  let fake = dir / "git"
  let marker = dir / "ready"
  let stdout = dir / "stdout"
  let stderr = dir / "stderr"
  fake.write("#!/bin/sh\nprintf '%s' \"$$\" > \"$DRIFT_READY\"\nexec sleep 60\n")
  let mode = process.run(process.command_argv("chmod", ["chmod", "+x", fake.display()]))?
  assert mode.exited_with(0), "cannot prepare fake git"
  let runtime = applet.current_exe()?.display()
  let script = process.script_path()?.resolve()?.parent() / "zxsh-drift.xsh"
  let argv = [runtime, script.display(), "--", "--check-distance", "--base", "base", "--head", "head"]
  let environment = {XSH_REPO: dir.display(), DRIFT_READY: marker.display(), PATH: dir.display() + ":" + e"PATH"?}
  let child = spawn process.command_argv(runtime, argv, env: environment, stdout: stdout, stderr: stderr)?
  defer { child.cancel(kill_after: 1s) }
  for _ in range(200) {
    break when marker.exists()?
    time.sleep(10ms)
  }
  assert marker.exists()?, "fake git did not start"
  let pid = marker.read_text()?.trim() as Int
  process.kill(child.pid, signal: signal)?
  guard let done = process.wait_timeout([child], 5s)? else { fail "interrupted drift process did not exit" }
  assert done.status.signaled() and done.status.signal_number()? == number, "incorrect signal status"
  assert stdout.read_text()? == "", "interruption wrote partial report"
  assert stderr.read_text()? == "zxsh-drift: interrupted; no comparison written\n", "incorrect interruption diagnostic"
  let probe = process.capture(process.command_argv("kill", ["kill", "-0", f"{pid}"]))?
  assert !probe.status.exited_with(0), "owned git child survived interruption"
  Ok(())
}

proc policy_case(runtime: Str, script: Str, dir: Path, merge: Str, count: Str, status: Int, out: Str, err: Str) {
  let pin = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
  let head = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
  let environment = {XSH_REPO: dir.display(), PATH: dir.display() + ":" + e"PATH"?, DRIFT_PIN: pin, DRIFT_HEAD: head, DRIFT_MERGE: merge, DRIFT_COUNT: count}
  let result = process.capture(process.command_argv(runtime, [runtime, script, "--check-distance", "--base", "base", "--head", "head"], env: environment, timeout: 10s))?
  assert result.status.exited_with(status), f"distance {count}: wrong status"
  assert (result.stdout as Str) == out and (result.stderr as Str) == err, f"distance {count}: output mismatch"
  Ok(())
}
proc policy() {
  let tmp = fs.tempdir()?
  defer { tmp.close() }
  let dir = tmp.host_path()?
  (dir / "git").write("""#!/bin/sh
[ "$1" = -C ] && [ "$2" = "$XSH_REPO" ] || exit 97
case "$3" in
rev-parse) [ "$#" -eq 6 ] && [ "$4" = --verify ] && [ "$5" = --end-of-options ] || exit 97
 case "$6" in 'base^{commit}') echo "$DRIFT_PIN" ;; 'head^{commit}') echo "$DRIFT_HEAD" ;; *) exit 97 ;; esac ;;
merge-base) [ "$#" -eq 5 ] && [ "$4" = "$DRIFT_PIN" ] && [ "$5" = "$DRIFT_HEAD" ] || exit 97; echo "$DRIFT_MERGE" ;;
rev-list) [ "$#" -eq 5 ] && [ "$4" = --count ] && [ "$5" = "$DRIFT_PIN..$DRIFT_HEAD" ] || exit 97; echo "$DRIFT_COUNT" ;;
*) exit 97 ;;
esac
""", mode: 0o755)?
  let runtime = applet.current_exe()?.display()
  let script = (process.script_path()?.resolve()?.parent() / "zxsh-drift.xsh").display()
  let pin = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
  let head = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
  policy_case(runtime, script, dir, pin, "0", 0, f"{pin}..{head} 0 commits\n", "")
  policy_case(runtime, script, dir, pin, "249", 0, f"{pin}..{head} 249 commits\n", "")
  policy_case(runtime, script, dir, pin, "250", 1, f"{pin}..{head} 250 commits\n", "zxsh-drift: error: 250-commit review threshold reached. Run the full comparison and qualify a new target\n")
  policy_case(runtime, script, dir, head, "0", 1, "", f"zxsh-drift: error: {pin} is not an ancestor of {head}. Inspect XSH history before retargeting\n")
  if p"/dev/full".exists()? {
    let environment = {XSH_REPO: dir.display(), PATH: dir.display() + ":" + e"PATH"?, DRIFT_PIN: pin, DRIFT_HEAD: head, DRIFT_MERGE: pin, DRIFT_COUNT: "250"}
    for arguments in [["--help"], ["--check-distance", "--base", "base", "--head", "head"]] {
      let status = process.run(process.command_argv(runtime, [runtime, script, @arguments], env: environment, stdout: p"/dev/full", stderr: dir / "full-error", timeout: 10s))?
      assert status.exited_with(120), "stdout failure not propagated"
      assert "failed to write stdout" in (dir / "full-error").read_text()?
    }
    print "test-zxsh-drift: failed stdout rejected for help and distance"
  }
  print "test-zxsh-drift: four Git-free policy controls passed"
  Ok(())
}

# Frozen schema-1 controls also distinguish a failed help query from an empty page.
type SourceRow = {kind: Str, status: Str, path: Str}
proc fixture() {
  let tmp = fs.tempdir()?
  defer { tmp.close() }
  let dir = tmp.host_path()?
  let repo = dir / "repo"
  let init = process.run(process.command_argv("git", ["git", "init", "-q", repo.display()]))?
  assert init.exited_with(0), "git init failed"
  let message = dir.display()
  let history = f"commit refs/heads/upstream\ncommitter Test <test@example.org> 1000000000 +0000\ndata {message.byte_len()}\n{message}\n\ncommit refs/heads/upstream\ncommitter Test <test@example.org> 1000000001 +0000\ndata 4\nnext\nM 100644 inline created.xsh\ndata 4\ntest\n\n"
  let imported = process.run(process.command_argv("git", ["git", "fast-import", "--quiet"], cwd: repo, stdin: bytes.from_text(history)))?
  assert imported.exited_with(0), "git import failed"
  let base_result = process.capture(process.command_argv("git", ["git", "-C", repo.display(), "rev-parse", "upstream~1"]))?
  let head_result = process.capture(process.command_argv("git", ["git", "-C", repo.display(), "rev-parse", "upstream"]))?
  assert base_result.status.exited_with(0) and head_result.status.exited_with(0), "revision lookup failed"
  let base = (base_result.stdout as Str).trim()
  let head = (head_result.stdout as Str).trim()
  let root = process.script_path()?.resolve()?.parent().parent()
  let oracles = root / ".work" / "tmp" / "xsh-oracle"
  oracles.mkdir()?
  let left = oracles / f"rev-{base}"
  let right = oracles / f"rev-{head}"
  assert !(left.exists()?) and !(right.exists()?), "fixture oracle already exists"
  defer { left.remove() }
  defer { right.remove() }
  let host = system.uname()?
  let triple = if host.sysname == "Linux" and host.machine == "x86_64" { "x86_64-unknown-linux-musl" } else if host.sysname == "Linux" and host.machine in ["arm64", "aarch64"] { "aarch64-unknown-linux-musl" } else if host.sysname == "Darwin" and host.machine == "arm64" { "aarch64-apple-darwin" } else { fail "unsupported host" }
  for revision in [base, head] {
    let tree = if revision == base { left } else { right }
    let cloned = process.run(process.command_argv("git", ["git", "clone", "-q", "--no-checkout", repo.display(), tree.display()]))?
    assert cloned.exited_with(0), "clone failed"
    let checked = process.run(process.command_argv("git", ["git", "-C", tree.display(), "checkout", "-q", "--detach", revision]))?
    assert checked.exited_with(0), "checkout failed"
    let bin = tree / "target" / triple / "verification"
    bin.mkdir()?
    (bin / "xsht").write("""#!/bin/sh
case "$1:$2" in
 test:--list-json) if [ -f .fail-tests ]; then echo broken >&2; exit 7; fi; if [ -f .drift ]; then printf '["shared/test","new/test"]\\n'; else printf '["shared/test","old/test"]\\n'; fi ;;
 --help:) printf 'common — description\\n' ;;
 help:common) [ ! -f .fail-help ] || exit 1 ;;
 api:summary) printf '{"modules":[{"name":"m","functions":[{"name":"f"}]}]}\\n' ;;
 api:--stdin) input=$(cat); [ "$input" = "api:m.f
module:m" ] || exit 2
 if [ -f .drift ]; then printf '{"matches":[{"id":"module:m","value":1},{"id":"api:m.new"}]}\\n'; else printf '{"matches":[{"id":"module:m","value":0},{"id":"api:m.old"}]}\\n'; fi ;;
 *) exit 1 ;;
esac
""", mode: 0o755)?
  }
  let runtime = applet.current_exe()?.display()
  let script = (root / "scripts" / "zxsh-drift.xsh").display()
  for control in ["matching", "right-fails", "left-fails", "selection-drift"] {
    if control == "right-fails" { (right / ".fail-help").write("")? }
    if control == "left-fails" { (right / ".fail-help").remove()?; (left / ".fail-help").write("")? }
    if control == "selection-drift" { (left / ".fail-help").remove()?; (right / ".drift").write("")? }
    let result = process.capture(process.command_argv(runtime, [runtime, script, "--base", base, "--head", head, "--json"], env: {XSH_REPO: repo.display()}, timeout: 30s))?
    assert result.status.exited_with(0) and (result.stderr as Str) == "", f"{control}: CLI failed"
    let changed: List[Str] = if control in ["matching", "selection-drift"] { [] } else { ["common"] }
    let none: List[Str] = []
    let rows: List[SourceRow] = [{kind: "A", status: "A", path: "created.xsh"}]
    let expected = {
      api: {added: if control == "selection-drift" { ["api:m.new"] } else { none }, base: 2, changed: if control == "selection-drift" { ["module:m"] } else { none }, head: 2, removed: if control == "selection-drift" { ["api:m.old"] } else { none }},
      base: {revision: base, worktree: left.display(), xsht: f"{left}/target/{triple}/verification/xsht"},
      commits: {ahead: 1, linear: true}, foundation_replay: null,
      head: {revision: head, worktree: right.display(), xsht: f"{right}/target/{triple}/verification/xsht"},
      native_tests: {added: if control == "selection-drift" { ["new/test"] } else { none }, base: 2, head: 2, removed: if control == "selection-drift" { ["old/test"] } else { none }}, schema: 1,
      semantic_sources_changed: none,
      source_xsh: {added: 1, base: 0, changes: rows, head: 1, modified: 0, removed: 0, renamed: 0},
      xsht: {commands_added: none, commands_removed: none, help_changed: changed},
    }
    assert (result.stdout as Str) == json.encode(expected, ensure_ascii: true)? + "\n", f"{control}: report mismatch"
    if control == "matching" and p"/dev/full".exists()? {
      for suffix in [[], ["--json"]] {
        let failed_output = process.run(process.command_argv(runtime, [runtime, script, "--base", base, "--head", head, @suffix], env: {XSH_REPO: repo.display()}, stdout: p"/dev/full", stderr: dir / "full-error", timeout: 30s))?
        assert failed_output.exited_with(120), "report write failure not propagated"
        assert "failed to write stdout" in (dir / "full-error").read_text()?
      }
    }
    if control in ["matching", "selection-drift"] {
      let text = process.capture(process.command_argv(runtime, [runtime, script, "--base", base, "--head", head], env: {XSH_REPO: repo.display()}, timeout: 30s))?
      let added_group = if control == "matching" { "{}" } else { "{'new': 1}" }
      let changes = if control == "matching" { "(+0, -0, 0 changed)" } else { "(+1, -1, 1 changed)" }
      let extra = if control == "matching" { "" } else { "api added: api:m.new\napi removed: api:m.old\napi changed: 1 ids; query either xsht api for details\n" }
      let delta = if control == "matching" { "+0, -0" } else { "+1, -1" }
      let wanted = f"zxsh-drift: {base} -> {head} (1 commits)\nsource .xsh: 0 -> 1 (+1 added, 0 modified, 0 removed, 0 renamed)\nsemantic sources: 0 files changed\nnative tests: 2 -> 2 ({delta}); added by area {added_group}\napi export: 2 -> 2 {changes}\nxsht commands: +0, -0; help changed: none\n{extra}foundation replay: not supplied; pass --replay ORACLE.log after scripts/xsh-oracle.sh check\n"
      assert text.status.exited_with(0) and (text.stdout as Str) == wanted and (text.stderr as Str) == "", f"{control}: text mismatch"
    }
  }
  (right / ".fail-tests").write("")?
  let failure = process.capture(process.command_argv(runtime, [runtime, script, "--base", base, "--head", head, "--json"], env: {XSH_REPO: repo.display()}, timeout: 30s))?
  assert failure.status.exited_with(1) and (failure.stdout as Str) == "" and (failure.stderr as Str) == f"zxsh-drift: error: could not read xsht test --list-json at {head}: broken\n", "oracle failure was not reported exactly"
  print "test-zxsh-drift: matching, selection drift, help and oracle failure controls passed"
  Ok(())
}
proc main() {
  policy()
  if args != ["--policy"] {
    assert args.is_empty(), "usage: test-zxsh-drift.xsh [--policy]"
    integration()
    fixture()
    signal_case("INT", 2)
    signal_case("TERM", 15)
    print "test-zxsh-drift: INT and TERM controls passed"
  }
  Ok(())
}
match main() {
  Ok(_) => exit 0
  Err(failure) => { eprint $failure.message; exit 1 }
}
