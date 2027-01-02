#!/usr/bin/env xsh
##! Exercise both reference comparison entry points with the running Rust XSH.

type Comparison = {passed: Bool, output: Str, errors: Str}

proc compare(runtime: Path, driver: Path, command: List[Str]) -> Result[Comparison] {
  let argv = [runtime.display(), driver.display(), @command]
  let got = process.capture(process.command_argv(runtime, argv, timeout: 10s))?
  {passed: got.status.exited_with(0), output: got.stdout.decode_lossy(), errors: got.stderr.decode_lossy()}
}

proc controls() {
  let runtime = applet.current_exe()?
  let driver = process.script_path()?.resolve()?.parent() / "zxsh-reference.xsh"
  let temporary = fs.tempdir()?
  defer { temporary.close() }
  let root = temporary.host_path()?
  # Root is validated lexically by the reference driver; this command does not
  # use it. The fixtures themselves stay in a regular temporary directory.
  let base = [(driver.parent().parent()).display(), "/srv/zxsh-reference"]
  let left = root / "left.jsonl"
  let right = root / "right.jsonl"
  let common_first = r"""{"event":"run_started","run_id":"first","selected":["z","a"]}
{"event":"case_started","run_id":"first","case_id":"a"}
{"event":"case_finished","run_id":"first","case_id":"a","outcome":"passed","reason":null}
{"event":"case_finished","run_id":"first","case_id":"z","outcome":"skipped","reason":{"detail":"note \"/tmp/xsh-test-1-2-3-left\" \u001c é"}}
{"event":"run_finished","run_id":"first","completed":2,"selected":2,"counts":{"passed":1,"skipped":1}}
"""
  let common_second = r"""{"event":"run_started","run_id":"second","selected":["a","z"]}
{"event":"case_finished","run_id":"second","case_id":"z","outcome":"skipped","reason":{"detail":"note \"/var/xsh-test-4-5-6-right\" é"}}
{"event":"case_finished","run_id":"second","case_id":"a","outcome":"passed","reason":{"detail":"an ignored passing detail"}}
{"event":"run_finished","run_id":"second","completed":2,"selected":2,"counts":{"skipped":1,"passed":1,"extra-zero":0}}
"""
  left.write(common_first)?
  right.write(common_second)?
  let command = ["compare", @base, left.display(), right.display()]
  let matched = compare(runtime, driver, command)?
  let expected = "zxsh-inventory: 2 and 2 cases (1 skipped, 1 passed), 0 differ\n"
  assert matched.passed and matched.output == expected and matched.errors == "", matched.output + matched.errors

  right.write(common_second.replace("right\\\" é", with: "right\\\" changed"))?
  let different = compare(runtime, driver, command)?
  assert !different.passed and different.output == "z\n  skipped: note \"<test-dir>\" é\n  skipped: note \"<test-dir>\" changed\nzxsh-inventory: 2 and 2 cases (1 skipped, 1 passed), 1 differ\n", different.output
  assert "native reference runs differ" in different.errors

  let originals = common_second.lines()
  let invalid_ledgers = [
    "",
    originals[0..originals.len() - 1].join("\n"),
    common_second + common_first,
    common_second.replace("\"case_id\":\"z\"", with: "\"case_id\":\"a\""),
    common_second.replace("\"run_id\":\"second\",\"case_id\":\"z\"", with: "\"run_id\":\"other\",\"case_id\":\"z\""),
    common_second.replace("\"selected\":[\"a\",\"z\"]", with: "\"selected\":[\"b\",\"z\"]"),
    common_second.replace("\"completed\":2", with: "\"completed\":1"),
    common_second.replace("\"passed\":1", with: "\"passed\":2"),
    common_second.replace("\"outcome\":\"skipped\"", with: "\"outcome\":\"future\""),
  ]
  for invalid in invalid_ledgers {
    right.write(invalid)?
    let rejected = compare(runtime, driver, command)?
    assert !rejected.passed and rejected.output == "" and rejected.errors != "", rejected.output + rejected.errors
  }

  let first_artifact = root / "zxsh-reference-first"
  let second_artifact = root / "zxsh-reference-second"
  first_artifact.mkdir()?
  second_artifact.mkdir()?
  (first_artifact / "sha256").write("unchanged product hashes")?
  (second_artifact / "sha256").write("unchanged product hashes")?
  (first_artifact / "first.jsonl").write(common_first)?
  # Use the matching ledger also for the actual CI entry point.
  (second_artifact / "second.jsonl").write(common_first)?
  (second_artifact / "second.log").write("harmless\nFAIL retained example\n")?
  let ci = compare(runtime, driver, ["compare-ci", @base, root.display()])?
  assert ci.passed and ci.output == "FAIL retained example\nzxsh-inventory: 2 and 2 cases (1 passed, 1 skipped), 0 differ\n" and ci.errors == "", ci.output + ci.errors

  let original_result = left.read_text()?
  assert original_result == common_first
  print "zxsh reference comparison: matching, differences, nine invalid ledgers and CI entry point passed"
}

controls()
