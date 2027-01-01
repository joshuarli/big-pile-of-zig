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
proc check() {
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
  let runtime = fp"{e"BPOZ_DRIFT_XSH"?}".resolve()?
  let harness = Harness(runtime: runtime.display(), script: helper.display(), repo: repo.display())
  run_case(harness, ["--check-distance", "--base", "upstream", "--head", "upstream"], 0, " 0 commits")
  run_case(harness, ["--check-distance", "--base", "upstream~249", "--head", "upstream"], 0, " 249 commits")
  # Threshold errors intentionally retain the distance line on stdout.
  let threshold = process.capture(process.command_argv(harness.runtime, [harness.runtime, harness.script, "--check-distance", "--base", "upstream~250", "--head", "upstream"], env: {XSH_REPO: harness.repo}, timeout: 10s))?
  assert threshold.status.exited_with(1), "250 commits accepted"
  assert " 250 commits" in threshold.stdout as Str and "review threshold reached" in threshold.stderr as Str, "threshold evidence missing"
  run_case(harness, ["--check-distance", "--base", "upstream", "--head", "upstream~1"], 1, "not an ancestor", err: true)
  run_case(harness, ["--check-distance", "--base", "missing", "--head", "upstream"], 1, "not a commit", err: true)
  run_case(harness, ["--check-distance", "--json"], 2, "cannot be combined", err: true)
  run_case(harness, ["--base", "upstream", "--head", "upstream"], 1, "same revision", err: true)
  run_case(harness, ["--base", "upstream~1", "--head", "upstream"], 1, "missing exact oracle worktree", err: true)
  print "test-zxsh-drift: 8 local CLI controls passed"
  Ok(())
}
match check() {
  Ok(_) => exit 0
  Err(failure) => { eprint $failure.message; exit 1 }
}
