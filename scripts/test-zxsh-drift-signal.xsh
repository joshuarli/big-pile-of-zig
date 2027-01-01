#!/usr/bin/env xsh
##! Signal controls for an active drift query and its owned child.

proc check(signal: Str, number: Int) {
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
  let runtime = e"BPOZ_DRIFT_XSH"?
  let script = process.script_path()?.resolve()?.parent() / "zxsh-drift.xsh"
  let argv = [runtime, script.display(), "--", "--check-distance", "--base", "base", "--head", "head"]
  let environment = {XSH_REPO: dir.display(), DRIFT_READY: marker.display(), PATH: dir.display() + ":" + e"PATH"?}
  let child = spawn process.command_argv(runtime, argv, env: environment, stdout: stdout, stderr: stderr)?
  defer { child.cancel(kill_after: 1s) }
  for _ in range(200) {
    break when marker.exists()
    time.sleep(10ms)
  }
  assert marker.exists(), "fake git did not start"
  let pid = marker.read_text()?.trim() as Int
  process.kill(child.pid, signal: signal)
  guard let done = process.wait_timeout([child], 5s)? else { fail "interrupted drift process did not exit" }
  assert done.status.signaled() and done.status.signal_number()? == number, "incorrect signal status"
  assert stdout.read_text()? == "", "interruption wrote partial report"
  assert stderr.read_text()? == "zxsh-drift: interrupted; no comparison written\n", "incorrect interruption diagnostic"
  let probe = process.run(process.command_argv("kill", ["kill", "-0", f"{pid}"]))?
  assert !probe.exited_with(0), "owned git child survived interruption"
  Ok(())
}
proc main() {
  check("INT", 2)
  check("TERM", 15)
  print "test-zxsh-drift-signal: INT and TERM controls passed"
  Ok(())
}
match main() {
  Ok(_) => exit 0
  Err(failure) => { eprint $failure.message; exit 1 }
}
