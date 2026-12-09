defer { print "cleanup" }
let plan = process.command_argv("sh", ["sh", "-c", r"trap 'echo plan-forwarded; exit 7' TERM; kill -TERM $PPID; sleep 0.5 & wait"])
let outcome = process.run(plan)
match outcome {
  Ok(s) => print "ok"
  Err(e) => print "handled"
}
print "after"
