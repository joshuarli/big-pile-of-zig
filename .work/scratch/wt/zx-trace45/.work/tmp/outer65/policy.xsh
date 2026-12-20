error OuterError = Failed(message: Str)
let plan = process.command_argv("/bin/sh", ["sh", "-c", "exit 7"], accept: [0])
if let Err(problem) = process.run(plan) {
  assert problem.kind == "unexpected-exit"
  let v = Err(problem, cause: OuterError.Failed(message: "why"))
  v?
}
