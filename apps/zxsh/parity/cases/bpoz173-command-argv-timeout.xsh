let quick = process.command_argv(p"/bin/sh", ["sh", "-c", "echo done"], p".", {}, b"", p"out", p"err", timeout: 5000ms)
print (process.run(quick)?.exit_code()?)
print (p"out".read_text()?)
let slow = process.command_argv(p"/bin/sh", ["sh", "-c", "sleep 5"], p".", {}, b"", p"out", p"err", false, false, timeout: 100ms)
match process.run(slow) {
  Ok(status) => print (status.exit_code()?)
  Err(e) => print (f"slow: {e.message}")
}
let named = process.command_argv(target: p"/bin/sh", argv: ["sh", "-c", "echo named; echo e >&2"], cwd: p".", env: {}, stdin: b"", stdout: p"out", stderr: p"out", stdout_append: true, stderr_append: true)
print (process.run(named)?.exit_code()?)
print (p"out".read_text()?)
