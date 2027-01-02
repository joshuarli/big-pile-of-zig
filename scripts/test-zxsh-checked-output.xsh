#!/usr/bin/env xsh
##! Offline controls for the checked-output driver, using the running Rust XSH.

type CliCase = {args: List[Str], error: Str}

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

  # Captures must remain pipes, rather than silently changing oracle behavior
  # by redirecting the compared executable straight to regular files.
  let pipe_check = dir / "descriptor candidate"
  pipe_check.write("#!/bin/sh\ncase \"$1\" in */bytes.xsh) [ -p /dev/fd/1 ] && [ -p /dev/fd/2 ] || exit 99 ;; esac\nexec \"$CHECKED_RUNTIME\" \"$@\"\n", mode: 0o700)?
  let descriptor_args = [runtime_text, driver.display(), "--reference", runtime_text, "--candidate", pipe_check.display(), "--echo-script", echo_text]
  let descriptors = process.capture(process.command_argv(runtime, descriptor_args, env: {CHECKED_RUNTIME: runtime_text}, timeout: 180s))?
  assert descriptors.status.exited_with(0), descriptors.stdout.decode_lossy() + descriptors.stderr.decode_lossy()
  print "captured descriptors: pipes"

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

  let invalid_cases: List[CliCase] = [
    {args: [runtime_text, driver.display()], error: "the following arguments are required: --reference, --candidate, --echo-script"},
    {args: [runtime_text, driver.display(), "--reference", runtime_text, "--candidate"], error: "argument --candidate: expected one argument"},
    {args: [runtime_text, driver.display(), "--unknown"], error: "unrecognized arguments: --unknown"},
  ]
  for item in invalid_cases {
    let arguments = item.args
    let invalid = process.capture(process.command_argv(runtime, arguments, timeout: 10s))?
    assert invalid.status.exited_with(2)
    assert "usage:" in invalid.stderr.decode_lossy() and item.error in invalid.stderr.decode_lossy()
  }
  let help = run.capture --bytes --timeout=10s $runtime $driver --help
  assert help.status.exited_with(0)
  assert "usage:" in help.stdout.decode_lossy() and "unchanged core/echo.xsh in the pinned XSH checkout" in help.stdout.decode_lossy()
  print "cli: malformed arguments rejected and help succeeds"

  let missing_args = [runtime_text, driver.display(), "--reference", runtime_text, "--candidate", (dir / "missing").display(), "--echo-script", echo_text]
  let missing = process.capture(process.command_argv(runtime, missing_args, timeout: 10s))?
  assert missing.status.exited_with(1)
  assert "checked-output:" in missing.stderr.decode_lossy()
  let not_executable = dir / "not-executable"
  not_executable.write("no", mode: 0o600)?
  let denied_args = [runtime_text, driver.display(), "--reference", runtime_text, "--candidate", not_executable.display(), "--echo-script", echo_text]
  let denied = process.capture(process.command_argv(runtime, denied_args, timeout: 10s))?
  assert denied.status.exited_with(1) and "not an executable file" in denied.stderr.decode_lossy()
  print "launch failure: diagnosed and rejected"
  if p"/dev/full".exists()? {
    let full_marker = dir / "full-marker"
    let recording = dir / "recording-reference"
    recording.write("#!/bin/sh\nprintf '%s' \"$1\" > \"$CHECKED_READY\"\nexec \"$CHECKED_RUNTIME\" \"$@\"\n", mode: 0o700)?
    let full_args = [runtime_text, driver.display(), "--reference", recording.display(), "--candidate", runtime_text, "--echo-script", echo_text]
    let full = process.run(process.command_argv(runtime, full_args, env: {CHECKED_READY: full_marker.display(), CHECKED_RUNTIME: runtime_text}, stdout: p"/dev/full", stderr: dir / "full-error", timeout: 30s))?
    assert full.exited_with(120), "write failure returned success"
    assert "failed to write stdout" in (dir / "full-error").read_text()?
    assert !(fp"{full_marker.read_text()?}".parent().exists()?), "write failure left scratch behind"
    let full_help = process.run(process.command_argv(runtime, [runtime_text, driver.display(), "--help"], stdout: p"/dev/full", stderr: dir / "full-error", timeout: 10s))?
    assert full_help.exited_with(120), "help write failure returned success"
    print "full output: rejected"
  }
  signal_case("INT", 2, dir, runtime, driver, echo_script, false)
  signal_case("TERM", 15, dir, runtime, driver, echo_script, true)
  print "interruptions: child terminated, reaped and scratch removed"
}

proc signal_case(signal: Str, number: Int, dir: Path, runtime: Path, driver: Path, echo_script: Path, pipe: Bool) {
  let marker = dir / f"ready-{signal}"
  let fake = dir / f"slow-{signal}"
  let skip = if pipe { "case \"$1\" in */pipe.xsh) ;; *) exec \"$CHECKED_RUNTIME\" \"$@\" ;; esac\n" } else { "" }
  fake.write("#!/bin/sh\n" + skip + "printf '%s\\n%s\\n' \"$$\" \"$1\" > \"$CHECKED_READY\"\nexec sleep 60\n", mode: 0o700)?
  let stdout = dir / f"stdout-{signal}"
  let stderr = dir / f"stderr-{signal}"
  let argv = [runtime.display(), driver.display(), "--reference", fake.display(), "--candidate", runtime.display(), "--echo-script", echo_script.display()]
  let child = spawn process.command_argv(runtime, argv, env: {CHECKED_READY: marker.display(), CHECKED_RUNTIME: runtime.display()}, stdout: stdout, stderr: stderr)?
  defer { child.cancel(kill_after: 1s) }
  for _ in range(500) { break when marker.exists()?; time.sleep(10ms) }
  assert marker.exists()?, "slow reference did not start"
  let lines = marker.read_text()?.trim().split("\n")
  let pid = lines[0] as Int
  let scratch = fp"{lines[1]}".parent()
  process.kill(child.pid, signal: signal)?
  guard let done = process.wait_timeout([child], 5s)? else { fail "interrupted comparison did not exit" }
  assert done.status.signaled() and done.status.signal_number()? == number, "incorrect signal status"
  let expected = if pipe { "bytes: matched\nordering: matched\nlarge: matched\nempty: matched\nwrite: matched\nflush: matched\n" } else { "" }
  assert stdout.read_text()? == expected, "interrupted comparison wrote an incomplete case"
  assert stderr.read_text()? == "checked-output: interrupted; comparison incomplete\n", "incorrect interrupt notice"
  assert !(scratch.exists()?), "scratch directory survived interruption"
  let probe = process.capture(process.command_argv("kill", ["kill", "-0", f"{pid}"]))?
  assert !probe.status.exited_with(0), "child survived interruption"
  Ok(())
}

check()
