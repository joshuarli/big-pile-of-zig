proc launch(command: Command) [process, error] -> Result[Status, ProcessError] {
  let status = process.run(command)?
  Ok(status)
}
let plan = process.command_argv("sh", ["sh", "-c", "kill -TERM \$\$"], accept: [0])
if let Err(problem) = try { process.run(plan)? } {
  print $problem.kind
  assert match problem {
    ProcessError.Signal {status: child} => { print f"{child == null}"
 true }
    else => false
  }
} else { assert false }
let redirect = process.command_argv("true", ["true"], stdout: p"/does-not-exist/out")
if let Err(problem) = process.run(redirect) {
  print $problem.kind
  assert match problem {
    ProcessError.Redirection {status: child} => { print f"{child == null}"
 true }
    else => false
  }
} else { assert false }
