let value = within 4s {
  defer { print "cleanup" }
  let plan = process.command_argv("sh", ["sh", "-c", r"trap 'echo scoped-plan-forwarded; exit 7' TERM; kill -TERM $PPID; sleep 0.5 & wait"])
  let outcome = process.run(plan)?
  42
}
print "unreachable"
