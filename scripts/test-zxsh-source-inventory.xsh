#!/usr/bin/env xsh
##! Source inventory controls: a native Rust XSH exercises the staged generator.

proc git(repo: Path, words: List[Str]) -> Result[Str] {
  let command: NonEmpty[Str] = ["git", "-C", repo.display(), @words]
  let result = run.capture --text @command
  fail result.stderr unless result.status.ok
  result.stdout
}

proc put(root: Path, name: Str, source: Str) {
  let file = root / name
  file.parent().mkdir()
  file.write(source)
}

type Observation = {code: Int, stdout: Str, stderr: Str}
proc invoke(driver: Path, words: List[Str]) -> Result[Observation] {
  let runtime = applet.current_exe()?
  let argv = [runtime.display(), driver.display(), @words]
  let result = process.capture(process.command_argv(runtime, argv, timeout: 10s))?
  {code: result.status.shell_code()?, stdout: result.stdout as Str, stderr: result.stderr as Str}
}

proc interruption_controls(driver: Path, root: Path, repo: Path, revision: Str) {
  let runtime = applet.current_exe()?
  let fake = root / "bin/git"
  fake.parent().mkdir()
  fake.write(f"#!{runtime}\n" + r"""fp"{e"INVENTORY_FAKE_PID"?}".write(f"{process.current_pid()?}")
time.sleep(60s)
""", mode: 0o700)
  for signal in ["TERM", "INT"] {
    let pidfile = root / f"git-{signal}.pid"
    let stdout = root / f"{signal}.stdout"
    let stderr = root / f"{signal}.stderr"
    let output = root / f"interrupted-{signal}"
    let argv = [runtime.display(), driver.display(), repo.display(), revision, output.display()]
    let child = spawn process.command_argv(
      runtime,
      argv,
      cwd: root,
      env: {PATH: fake.parent().display() + ":" + e"PATH"?, INVENTORY_FAKE_PID: pidfile},
      stdout:,
      stderr:,
      new_session: true,
    )?
    defer child.cancel(signal: "KILL", kill_after: 0ms)
    for _ in range(100) {
      break when pidfile.exists()
      time.sleep(20ms)
    }
    assert pidfile.exists()?, "fake Git did not start"
    let pid = pidfile.read_text()?.trim() as Int
    process.kill(child.pid, signal:)
    guard let done = process.wait_timeout([child], 5s)? else { fail "inventory did not stop" }
    assert done.status.signaled() and done.status.signal_number()? == process.signal(signal)?.number
    assert ! output.exists()? and stdout.read_text()? == "" and stderr.read_text()? == ""
    assert !(process.kill(pid, signal: "0") is Ok(_)), "owned Git child remained alive"
  }
}

proc controls() {
  let driver = process.script_path()?.resolve()?.parent() / "zxsh-source-inventory.xsh"
  let temp = fs.tempdir()?
  defer { temp.close() }
  let root = temp.host_path()?
  let repo = root / "repo"
  repo.mkdir()
  let _ = git(repo, ["init", "-q"])?
  let _ = git(repo, ["config", "user.name", "Source inventory fixture"])?
  let _ = git(repo, ["config", "user.email", "fixture@example.invalid"])?
  let _ = git(repo, ["config", "core.quotePath", "false"])?
  put(repo, "core/aliases.json", r"""{"aliases":[{"name":"z","target":"a"},{"name":"z","target":"a"},{"name":"[","target":"a"}]}""")
  put(repo, "core/a.xsh", "# platform:  \tlinux\r\nprint 1\n")
  put(repo, "core/.xsh", "")
  put(repo, "core/lib/l.xsh", "")
  put(repo, "core/tests/t.xsh", "")
  put(repo, "core/other/o.xsh", "")
  put(repo, "tests/fixtures/f.xsh", "")
  put(repo, "tests/t.xsh", "# platform: macos\u{001c}\n")
  put(repo, "docs/snippets/guide/01-a.xsh", "# error: z.d\n# error: a-b\n# error: z.d\n")
  put(repo, "docs/snippets/guide/support.xsh", "# error: INVALID\n")
  put(repo, "docs/snippets/guide/rejected/01-no.xsh", "# error: bad.code\n")
  put(repo, "docs/snippets/api/subject.xsh", "")
  put(repo, "docs/snippets/spec/١-example.xsh", "")
  put(repo, "stdlib/s.xsh", "")
  put(repo, "showcase/show.xsh", "")
  put(repo, "examples/e.xsh", "")
  put(repo, "dev/d.xsh", "")
  put(repo, "bench/b.xsh", "")
  put(repo, "formal/f.xsh", "")
  put(repo, "crates/c.xsh", "")
  put(repo, "tools/t.xsh", "")
  put(repo, "other.xsh", "")
  put(repo, "ignore.txt", "# error: not-inventory\n")
  let _ = git(repo, ["add", "."])?
  let _ = git(repo, ["commit", "-qm", "fixture"])?
  let revision = git(repo, ["rev-parse", "HEAD"])?.trim()
  # Dirty working bytes must never replace the selected Git blobs.
  put(repo, "core/a.xsh", "# platform: dirty\n")
  let output = root / "out"
  let words = [repo.display(), revision, output.display()]
  let good = invoke(driver, words)?
  assert good.code == 0 and good.stderr == "", good.stderr
  let files = (output / "files.tsv").read_text()?
  let snippets = (output / "snippets.tsv").read_text()?
  let core = (output / "core.tsv").read_text()?
  assert good.stdout == "zxsh-inventory: files.tsv: 21 rows\nzxsh-inventory: snippets.tsv: 5 rows\nzxsh-inventory: core.tsv: 4 rows\n", good.stdout
  assert files == "path\tcategory\tplatform\nbench/b.xsh\tbench\tany\ncore/.xsh\tcore-command\tany\ncore/a.xsh\tcore-command\tlinux\ncore/lib/l.xsh\tcore-lib\tany\ncore/other/o.xsh\tcore-other\tany\ncore/tests/t.xsh\tcore-test\tany\ncrates/c.xsh\tcrate-fixture\tany\ndev/d.xsh\tdev\tany\ndocs/snippets/api/subject.xsh\tsnippet\tany\ndocs/snippets/guide/01-a.xsh\tsnippet\tany\ndocs/snippets/guide/rejected/01-no.xsh\tsnippet\tany\ndocs/snippets/guide/support.xsh\tsnippet\tany\ndocs/snippets/spec/١-example.xsh\tsnippet\tany\nexamples/e.xsh\texample\tany\nformal/f.xsh\tformal\tany\nother.xsh\tother\tany\nshowcase/show.xsh\tshowcase\tany\nstdlib/s.xsh\tstdlib\tany\ntests/fixtures/f.xsh\tfixture\tany\ntests/t.xsh\ttest\tmacos\ntools/t.xsh\ttool\tany\n", files
  assert snippets == "path\tkind\texpected_codes\ndocs/snippets/api/subject.xsh\texample\t-\ndocs/snippets/guide/01-a.xsh\texample\ta-b,z.d\ndocs/snippets/guide/rejected/01-no.xsh\trejected\tbad.code\ndocs/snippets/guide/support.xsh\tsupport\t-\ndocs/snippets/spec/١-example.xsh\texample\t-\n", snippets
  assert core == "name\tpath\talias_of\n.xsh\tcore/.xsh\t-\n[\tcore/a.xsh\ta\na\tcore/a.xsh\t-\nz\tcore/a.xsh\ta\n", core

  let usage = invoke(driver, [])?
  assert usage.code == 2 and usage.stdout == "" and "usage:" in usage.stderr
  let repeated = invoke(driver, words)?
  assert repeated.code == 1 and repeated.stdout == "" and "refusing existing output" in repeated.stderr
  assert (output / "files.tsv").read_text()? == files
  for target in ["HEAD", "0000000000000000000000000000000000000000"] {
    let missing = root / "missing"
    let bad = invoke(driver, [repo.display(), target, missing.display()])?
    assert bad.code == 1 and bad.stdout == "" and bad.stderr != "" and ! missing.exists()?
  }
  put(repo, "core/aliases.json", "not json")
  let _ = git(repo, ["add", "."])?
  let _ = git(repo, ["commit", "-qm", "bad alias"])?
  let invalid = git(repo, ["rev-parse", "HEAD"])?.trim()
  let bad_output = root / "bad"
  let malformed = invoke(driver, [repo.display(), invalid, bad_output.display()])?
  assert malformed.code == 1 and malformed.stdout == "" and malformed.stderr != "" and ! bad_output.exists()?
  (repo / "core/aliases.json").remove()
  let _ = git(repo, ["add", "-A"])?
  let _ = git(repo, ["commit", "-qm", "missing alias"])?
  let deleted = git(repo, ["rev-parse", "HEAD"])?.trim()
  let incomplete = invoke(driver, [repo.display(), deleted, bad_output.display()])?
  assert incomplete.code == 1 and incomplete.stdout == "" and incomplete.stderr != "" and ! bad_output.exists()?
  interruption_controls(driver, root, repo, revision)
  print "zxsh source inventory: exact Git blobs, source categories, diagnostic codes, aliases, six rejection and two signal controls passed"
}

controls()
