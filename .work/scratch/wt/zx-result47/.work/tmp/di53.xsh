let plan = process.command_argv("sh", ["sh", "-c", "exit 7"], accept: [0])
if let Err(problem) = process.run(plan) {
  print $problem.kind
  assert match problem {
    ProcessError.UnexpectedExit {status: child} => { print f"{child == null}"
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
