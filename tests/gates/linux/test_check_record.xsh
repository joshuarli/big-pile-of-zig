##! Replay the frozen single-record CLI contract using the actual native checker.
##! Each fixture carries historical bytes and an independent expected outcome.

proc require(condition: Bool, message: Str) {
  guard condition else { return Err(error.failure(message)) }
  Ok(())
}

proc text(row: Map[Any], key: Str) -> Result[Str, Error] {
  row.get(key)?.require()
}

proc setup(row: Map[Any], root: Path) {
  let record = root / "results.json"
  let payload = text(row, "payload")?
  match text(row, "setup")? {
    "record" => record.write(payload)
    "absent" => Ok(())
    "dir" => record.mkdir()
    "symlink" | "symlink-chain" => {
      let target = root / "symlink-target"
      target.write(payload)
      if text(row, "setup")? == "symlink-chain" {
        let hop = root / "symlink-hop"
        hop.symlink(to: target)
        record.symlink(to: hop)
      } else {
        record.symlink(to: target)
      }

      Ok(())
    }
    "dangling" => record.symlink(to: root / "missing-target")
    "symlink-dir" => {
      let target = root / "directory-target"
      target.mkdir()
      record.symlink(to: target)
    }
    else => Err(error.failure("unknown frozen fixture setup"))
  }
}

proc replay(row: Map[Any], runtime: Path, checker: Path) {
  let scratch = fs.tempdir()?
  defer { scratch.close() }
  let scratch_path = scratch.host_path()?
  let id = text(row, "id")?
  setup(row, scratch_path)
  let arguments = row.get("argv")?.require(List[Str])?
  let command = [
    runtime.display(),
    checker.display(),
    "--",
    @[value.replace("{root}", with: scratch_path.display()) for value in arguments],
  ]
  let stdout = scratch_path / "stdout"
  let stderr = scratch_path / "stderr"
  let status = process.run(
    process.command_argv(
      runtime,
      command,
      cwd: scratch_path,
      env: {EXPECTED_REVISION: text(row, "env_revision")?},
      stdout:,
      stderr:,
      timeout: 15s,
    ),
  )?
  let expected = row.get("expected")?.require(Map[Any])?
  let actual_out = stdout.read_text()?
  let actual_err = stderr.read_text()?.replace(scratch_path.display(), with: "{root}").replace(
    f"usage: {checker} ",
    with: "usage: CHECKER ",
  )
  let expected_err = text(expected, "stderr")?
  let mode = text(expected, "mode")?
  let error_matches = match mode {
    "exact" => actual_err == expected_err,
    "prefix" => actual_err.starts_with(expected_err),
    "detail" => actual_err.starts_with(expected_err) and ! actual_err[expected_err.byte_len()..actual_err.byte_len()].trim()
      .is_empty(),
    else => false,
  }
  let code = expected.get("status")?.require(Int)?
  require(
    status.exited_with(code) and actual_out == text(expected, "stdout")? and error_matches,
    f"{id}: expected {code} {expected_err}, got {status.shell_code()?} {actual_out}{actual_err}",
  )
  print (json.encode({id: id, status: status.shell_code()?, stdout: actual_out, stderr: actual_err})?)
  Ok(())
}

proc check() {
  let here = process.script_path()?.resolve()?.parent()
  let runtime = p"/proc/self/exe".resolve()?
  let checker = here / "check_record.xsh"
  let cases = (here / "test_check_record_cases.jsonl").read_text()?.split("\n")
  var ids: Map[Int] = {}
  var legacy = 0
  var strict = 0
  for line in cases {
    continue when line.is_empty()
    let row = json.decode(line)?.require(Map[Any])?
    let id = text(row, "id")?
    require(id not in ids.keys(), f"duplicate fixture ID {id}")
    ids = ids.set(id, 1)
    match text(row, "contract")? {
      "legacy" => legacy += 1
      "strict" => strict += 1
      else => return Err(error.failure("unknown fixture contract"))
    }

    replay(row, runtime, checker)
  }

  require(ids.keys().len() == 93 and legacy == 29 and strict == 64, "frozen 93-case denominator changed")
  print "test-check-record: 93/93 CLI contract controls; 29 exact legacy, 64 strict malformed"
  Ok(())
}

match check() {
  Ok(_) => exit 0
  Err(failure) => {
    eprint $failure.message
    exit 1
  }
}
