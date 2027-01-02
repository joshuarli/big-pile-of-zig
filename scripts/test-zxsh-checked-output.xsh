#!/usr/bin/env xsh
##! Offline controls for the checked-output driver, using the running Rust XSH.

proc check() {
  let runtime = applet.current_exe()?
  let driver = process.script_path()?.resolve()?.parent() / "zxsh-checked-output.xsh"
  let temp = fs.tempdir()?
  defer { temp.close() }
  let dir = temp.host_path()?
  # Standalone echo fixture; it deliberately distinguishes EBADF from EPIPE.
  let echo_script = dir / "echo fixture.xsh"
  echo_script.write("""io.write_stdout("payload")?
match io.flush_stdout() {
  Err(error) => {
    if error.errno == 9 { eprint "echo: write error: Bad file descriptor"; exit 1 }
    if error.errno == 32 { exit 141 }
    exit 40
  }
  Ok(_) => { exit 0 }
}
""")
  let runtime_text = runtime.display()
  let echo_text = echo_script.display()
  let positive_args = [runtime_text, driver.display(), "--candidate=" + runtime_text, "--echo-script", echo_text, "--reference", runtime_text]
  let positive = process.capture(process.command_argv(runtime, positive_args, timeout: 180s))?
  assert positive.status.exited_with(0), positive.stderr.decode_lossy()
  let output = positive.stdout.decode_lossy()
  for name in ["bytes", "ordering", "large", "empty", "write", "flush", "pipe", "print", "echo-closed", "echo-pipe", "--help broken pipe", "-h broken pipe", "--version broken pipe", "-V broken pipe"] {
    assert f"{name}: matched\n" in output, name
  }
  assert positive.stderr == b""
  print "positive: 14/14 contracts"

  let always_fail = dir / "always fail"
  always_fail.write("#!/bin/sh\nexit 1\n", mode: 0o700)
  let negative_args = [runtime_text, driver.display(), "--reference", runtime_text, "--candidate", always_fail.display(), "--echo-script", echo_text]
  let negative = process.capture(process.command_argv(runtime, negative_args, timeout: 180s))?
  assert negative.status.exited_with(1)
  let errors = negative.stdout.decode_lossy()
  assert "bytes: expected (0, b'A\\x00\\xff', b''), reference (0, b'A\\x00\\xff', b''), candidate (1, b'', b'')" in errors
  assert "flush: expected (41, b'', b''), reference (41, b'', b''), candidate (1, b'', b'')" in errors
  assert "pipe: expected (42, b'', b''), reference (42, b'', b''), candidate (1, b'', b'')" in errors
  assert "echo-pipe: expected (141, b'', b''), reference (141, b'', b''), candidate (1, b'', b'')" in errors
  assert "--version broken pipe: reference (1, b'', b'xsh: failed to write stdout: Broken pipe (os error 32)\\n'), candidate (1, b'', b'')" in errors
  assert negative.stderr == b""
  print "different binary: rejected with exact byte and descriptor diagnostics"

  # Agreement alone must not hide two equally incorrect implementations.
  let always_pass = dir / "always pass"
  always_pass.write("#!/bin/sh\nexit 0\n", mode: 0o700)
  let same_bad_args = [runtime_text, driver.display(), "--reference", always_pass.display(), "--candidate", always_pass.display(), "--echo-script", echo_text]
  let same_bad = process.capture(process.command_argv(runtime, same_bad_args, timeout: 180s))?
  assert same_bad.status.exited_with(1)
  assert "flush: expected (41, b'', b''), reference (0, b'', b''), candidate (0, b'', b'')" in same_bad.stdout.decode_lossy()
  print "common wrong answer: rejected against independent expectations"

  # Python's raw subprocess return code is negative when a child is signaled.
  let signaled = dir / "signal candidate"
  signaled.write("#!/bin/sh\nkill -TERM $$\n", mode: 0o700)
  let signal_args = [runtime_text, driver.display(), "--reference", runtime_text, "--candidate", signaled.display(), "--echo-script", echo_text]
  let signal_result = process.capture(process.command_argv(runtime, signal_args, timeout: 180s))?
  assert signal_result.status.exited_with(1)
  assert "candidate (-15, b'', b'')" in signal_result.stdout.decode_lossy()
  print "signal: negative wait status retained"

  for arguments in [
    [runtime_text, driver.display()],
    [runtime_text, driver.display(), "--reference", runtime_text, "--candidate"],
    [runtime_text, driver.display(), "--unknown"],
  ] {
    let invalid = process.capture(process.command_argv(runtime, arguments, timeout: 10s))?
    assert invalid.status.exited_with(2)
    assert "usage:" in invalid.stderr.decode_lossy()
  }
  let help = run.capture --bytes --timeout=10s $runtime $driver --help
  assert help.status.exited_with(0)
  assert "usage:" in help.stdout.decode_lossy()
  print "cli: malformed arguments rejected and help succeeds"

  let missing_args = [runtime_text, driver.display(), "--reference", runtime_text, "--candidate", (dir / "missing").display(), "--echo-script", echo_text]
  let missing = process.capture(process.command_argv(runtime, missing_args, timeout: 10s))?
  assert missing.status.exited_with(1)
  assert "checked-output:" in missing.stderr.decode_lossy()
  print "launch failure: diagnosed and rejected"
}

check()
