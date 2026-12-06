proc nested() [process, io, error] -> Result[Status] {
  defer { print "nested cleanup" }
  let plan = process.command_argv("sh", ["sh", "-c", r"trap 'echo child-forwarded; exit 7' TERM; kill -TERM $PPID; sleep 0.5 & wait"])
  let outcome = process.run(plan)?
  Ok(outcome)
}
defer { print "entry cleanup" }
let outcome = nested()?
print "unreachable"
