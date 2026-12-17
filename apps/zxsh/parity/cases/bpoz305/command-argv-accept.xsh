proc main() [process, error] {
  let accepted_command = process.command_argv("sh", ["sh", "-c", "exit 1"], accept: [0, 1])
  let accepted = process.run(accepted_command)?
  print f"accepted {accepted.exit_code()?}"
  let rejected_command = process.command_argv("sh", ["sh", "-c", "exit 2"], accept: [0, 1])
  let rejected = process.run(rejected_command)
  test.error_kind(rejected, "unexpected-exit")?
  print "run-rejected"
  let child = spawn rejected_command?
  let waited = wait child
  test.error_kind(waited, "unexpected-exit")?
  print "wait-rejected"
  let signal_command = process.command_argv("sh", ["sh", "-c", "kill -TERM $$"], accept: [0, 143])
  let signalled = process.run(signal_command)
  test.error_kind(signalled, "signal")?
  print "signal-rejected"
}
