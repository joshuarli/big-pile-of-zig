test unix_fake_tty_is_inherited_by_child { |ctx|
  let dir = test.temp_dir(ctx, name: "unix-fake")?
  let log = fp"{dir}/calls.jsonl"
  test.error_kind(test.unix_fake(ctx, {log: true}), "test-unix-fake")
  test.unix_fake(ctx, {tty: "/dev/fake-tty", log: log})?
  let child = test.run_xsh(ctx, r"""print unix.tty()?
let attrs = unix.tty_attrs(-1)?
assert attrs.ispeed == 0 and attrs.raw
unix.set_tty_attrs({...attrs, ispeed: 0}, -1, "now")?
""")?
  assert child.success, child.stderr
  assert child.stdout == "/dev/fake-tty\n"
  assert log.read_lines()? == [
    r"""{"op":"tty","tty":"/dev/fake-tty"}""",
    r"""{"fd":"-1","op":"tty_attrs"}""",
    r"""{"fd":"-1","op":"set_tty_attrs"}""",
  ]
}

test unix_replay_checks_and_consumes_tty_operations { |ctx|
  let file = test.temp_file(ctx, name: "tty.replay", contents: b"tty tty=terminal\ntty_attrs ?fd=12\n")?
  test.unix_fake(ctx, {replay: file})?
  let child = test.run_xsh(ctx, r"""print unix.tty()?
assert unix.tty_attrs(12)?.raw
""")?
  assert child.success, child.stderr
  assert child.stdout == "terminal\n"
  let partial = test.run_xsh(ctx, r"""print unix.tty()?""")?
  assert !partial.success
  assert "replay incomplete: line 2" in partial.stderr
  let wrong = test.run_xsh(ctx, r"""let _ = unix.tty_attrs(12)?""")?
  assert !wrong.success
  assert "expected `tty`, observed `tty_attrs`" in wrong.stderr
}

test unix_fake_exec_env_validates_without_replacing_the_script { |ctx|
  let log = test.temp_file(ctx, name: "exec.log", contents: b"")?
  test.unix_fake(ctx, {log: log})?
  let child = test.run_xsh(ctx, r"""let plan = process.command_argv("unavailable-executable", ["unavailable-executable", "one"])
let bad: Map[Str, Str] = {"": "bad"}
let environment: Map[Str, Str] = {TOKEN: "data"}
test.error_kind(unix.exec_env(plan, bad), "unix-exec-env")
unix.exec_env(plan, environment, argv0: "shown")?
print "continued"
""")?
  assert child.success, child.stderr
  assert child.stdout == "continued\n"
  assert log.read_lines()?.len() == 1
  assert "\"command\":\"unavailable-executable\"" in log.read_text()?
  assert "\"argv0\":\"shown\"" in log.read_text()?
}
